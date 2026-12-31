// Package crashreport accepts opt-in crash reports from devices. The payload is
// allowlisted, redacted again on the server and stored without any user, tenant,
// school or financial fields. A school policy can force reporting off per tenant.
package crashreport

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"unicode/utf8"
)

const (
	Format              = "campuscore.crash-report"
	Version             = 1
	MaxBodyBytes        = 16 << 10
	MaxStackTraceRunes  = 4000
	MaxBuildIDLength    = 64
	DefaultStoreFile    = "crash_reports.jsonl"
	DefaultMaxFileBytes = int64(512 << 10)
	DefaultMaxBackups   = 5
	redactedHome        = "[redacted-home]"
	redactedSecret      = "[redacted-secret]"
	redactedEmail       = "[redacted-email]"
	redactedQuery       = "[redacted-query]"
	redactedNumber      = "[redacted-number]"
	truncatedStackLabel = "...[truncated]"
)

var (
	ErrInvalid  = errors.New("crashreport: invalid report")
	ErrPolicy   = errors.New("crashreport: crash reporting is off for this school")
	ErrNoStore  = errors.New("crashreport: store is not configured")
	ErrTenant   = errors.New("crashreport: tenant is required")
	allowedErrs = map[string]bool{
		"StateError": true, "ArgumentError": true, "FormatException": true,
		"RangeError": true, "TypeError": true, "UnsupportedError": true,
		"PlatformException": true, "Exception": true, "OtherError": true,
	}
	buildIDPattern = regexp.MustCompile(`^[A-Za-z0-9._+-]+$`)
	redactions     = []struct {
		pattern *regexp.Regexp
		replace string
	}{
		{regexp.MustCompile(`(?i)[A-Za-z]:\\Users\\[^\\/:*?"<>|\r\n]+`), redactedHome},
		{regexp.MustCompile(`/(?:home|Users)/[^/\s]+`), redactedHome},
		{regexp.MustCompile(`(?i)(Bearer|Token|ApiKey|Secret|Password)\s*[:=]?\s*[A-Za-z0-9._~+/=-]+`), redactedSecret},
		{regexp.MustCompile(`eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+`), redactedSecret},
		{regexp.MustCompile(`\b[A-Za-z0-9_-]{32,}\b`), redactedSecret},
		{regexp.MustCompile(`[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}`), redactedEmail},
		{regexp.MustCompile(`[?&][^\s]+`), redactedQuery},
		{regexp.MustCompile(`\+?\d[\d\s-]{7,}\d`), redactedNumber},
		{regexp.MustCompile(`\b\d{5,}\b`), redactedNumber},
	}
)

// Input is the wire body a device sends. Unknown fields are rejected by the decoder.
type Input struct {
	Format     string `json:"format"`
	Version    int    `json:"version"`
	BuildID    string `json:"buildId"`
	ErrorType  string `json:"errorType"`
	StackTrace string `json:"stackTrace"`
}

// Report is the normalized, redacted form that is stored.
type Report struct {
	BuildID    string `json:"buildId"`
	ErrorType  string `json:"errorType"`
	StackTrace string `json:"stackTrace"`
}

// Normalize validates the format and version, restricts the error type, sanitizes
// the build id and redacts the stack trace again on the server.
func Normalize(in Input) (Report, error) {
	if strings.TrimSpace(in.Format) != Format {
		return Report{}, fmt.Errorf("%w: unsupported format", ErrInvalid)
	}
	if in.Version != Version {
		return Report{}, fmt.Errorf("%w: unsupported version", ErrInvalid)
	}
	return Report{
		BuildID:    SanitizeBuildID(in.BuildID),
		ErrorType:  AllowedErrorType(in.ErrorType),
		StackTrace: RedactStackTrace(in.StackTrace),
	}, nil
}

// SanitizeBuildID keeps only build-safe characters, up to 64; anything else is unknown.
func SanitizeBuildID(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if trimmed == "" || len(trimmed) > MaxBuildIDLength || !buildIDPattern.MatchString(trimmed) {
		return "unknown"
	}
	return trimmed
}

// AllowedErrorType returns an allowlisted error category.
func AllowedErrorType(raw string) string {
	trimmed := strings.TrimSpace(raw)
	if allowedErrs[trimmed] {
		return trimmed
	}
	return "OtherError"
}

// RedactStackTrace removes personal, secret and school-data patterns and caps size.
func RedactStackTrace(raw string) string {
	text := raw
	for _, r := range redactions {
		text = r.pattern.ReplaceAllString(text, r.replace)
	}
	runes := []rune(text)
	if len(runes) > MaxStackTraceRunes {
		text = string(runes[:MaxStackTraceRunes]) + truncatedStackLabel
	}
	return text
}

// Policy decides whether a tenant may send crash reports. A school in
// DisabledTenants is forced off even when reporting is generally allowed.
type Policy struct {
	GlobalAllowed   bool
	DisabledTenants map[string]bool
}

// Allowed reports whether the tenant may send crash reports.
func (p Policy) Allowed(tenantID string) bool {
	if !p.GlobalAllowed {
		return false
	}
	return !p.DisabledTenants[strings.TrimSpace(tenantID)]
}

// StoreOptions sets the size rotation and backup retention of a FileStore.
// Zero or negative values use the defaults (512 KiB and 5 backup files).
type StoreOptions struct {
	MaxBytes   int64
	MaxBackups int
}

// FileStore appends reports as JSONL to one file. Each line has only the
// redacted report fields and a received timestamp. Before an append would pass
// MaxBytes, the current file rotates to <file>.1 and older backups shift up to
// <file>.MaxBackups; files beyond the retention limit are deleted.
type FileStore struct {
	dir        string
	path       string
	mu         sync.Mutex
	maxBytes   int64
	maxBackups int
}

// NewFileStore prepares an append-only JSONL store in dir with default limits.
func NewFileStore(dir string) (*FileStore, error) {
	return NewFileStoreWithOptions(dir, StoreOptions{})
}

// NewFileStoreWithOptions prepares a JSONL store with explicit rotation and
// retention limits, and prunes any stale backups beyond the limit.
func NewFileStoreWithOptions(dir string, opts StoreOptions) (*FileStore, error) {
	trimmed := strings.TrimSpace(dir)
	if trimmed == "" {
		return nil, ErrNoStore
	}
	if err := os.MkdirAll(trimmed, 0o700); err != nil {
		return nil, err
	}
	if opts.MaxBytes <= 0 {
		opts.MaxBytes = DefaultMaxFileBytes
	}
	if opts.MaxBackups <= 0 {
		opts.MaxBackups = DefaultMaxBackups
	}
	store := &FileStore{
		dir:        trimmed,
		path:       filepath.Join(trimmed, DefaultStoreFile),
		maxBytes:   opts.MaxBytes,
		maxBackups: opts.MaxBackups,
	}
	if err := store.pruneBackupsLocked(); err != nil {
		return nil, err
	}
	return store, nil
}

// Path returns the JSONL file path.
func (s *FileStore) Path() string { return s.path }

// BackupPath returns the rotated file path for backup index n (1 is newest).
func (s *FileStore) BackupPath(n int) string {
	if s == nil || s.path == "" || n <= 0 {
		return ""
	}
	return s.path + "." + strconv.Itoa(n)
}

func (s *FileStore) pruneBackupsLocked() error {
	matches, err := filepath.Glob(s.path + ".*")
	if err != nil {
		return err
	}
	prefix := s.path + "."
	for _, match := range matches {
		n, err := strconv.Atoi(strings.TrimPrefix(match, prefix))
		if err != nil || n <= s.maxBackups {
			continue
		}
		if err := os.Remove(match); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
	}
	return nil
}

func (s *FileStore) rotateIfNeededLocked(incoming int64) error {
	info, err := os.Stat(s.path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if err == nil && info.Size() > 0 && info.Size()+incoming > s.maxBytes {
		if err := os.Remove(s.BackupPath(s.maxBackups)); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		for i := s.maxBackups - 1; i >= 1; i-- {
			if err := os.Rename(s.BackupPath(i), s.BackupPath(i+1)); err != nil && !errors.Is(err, os.ErrNotExist) {
				return err
			}
		}
		if err := os.Rename(s.path, s.BackupPath(1)); err != nil {
			return err
		}
	}
	return s.pruneBackupsLocked()
}

// Append writes one redacted line and flushes it. It rotates first when the
// append would pass the configured size limit.
func (s *FileStore) Append(receivedAt string, report Report) error {
	if s == nil || s.path == "" {
		return ErrNoStore
	}
	line, err := json.Marshal(struct {
		ReceivedAt string `json:"receivedAt"`
		Report
	}{ReceivedAt: receivedAt, Report: report})
	if err != nil {
		return err
	}
	payload := append(line, '\n')
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.rotateIfNeededLocked(int64(len(payload))); err != nil {
		return err
	}
	f, err := os.OpenFile(s.path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	defer f.Close()
	if _, err := f.Write(payload); err != nil {
		return err
	}
	return f.Sync()
}

// ValidUTF8 reports whether the report fields are valid text.
func ValidUTF8(s string) bool { return utf8.ValidString(s) }

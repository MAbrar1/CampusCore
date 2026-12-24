package keys

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

const (
	defaultKeySize   = 32
	defaultRetention = 30 * 24 * time.Hour
)

// FileConfig configures the development file-backed key provider.
type FileConfig struct {
	Path         string
	InitialKeyID string
	Retention    time.Duration
	KeySize      int
	Now          func() time.Time
}

type fileRecord struct {
	ID        string     `json:"id"`
	State     State      `json:"state"`
	Material  string     `json:"material"`
	CreatedAt time.Time  `json:"createdAt"`
	RetiredAt *time.Time `json:"retiredAt,omitempty"`
	ExpiresAt *time.Time `json:"expiresAt,omitempty"`
}

type fileData struct {
	ActiveKeyID string       `json:"activeKeyId"`
	Keys        []fileRecord `json:"keys"`
}

// FileProvider is the file-based development implementation. It writes key
// material to one 0600 file and never logs the material.
type FileProvider struct {
	mu        sync.Mutex
	path      string
	now       func() time.Time
	retention time.Duration
	keySize   int
	active    string
	keys      map[string]Key
}

// NewFileProvider opens the key file, or creates it with one initial key.
func NewFileProvider(cfg FileConfig) (*FileProvider, error) {
	path := strings.TrimSpace(cfg.Path)
	if path == "" {
		return nil, fmt.Errorf("%w: path is required", ErrInvalid)
	}
	now := cfg.Now
	if now == nil {
		now = time.Now
	}
	retention := cfg.Retention
	if retention <= 0 {
		retention = defaultRetention
	}
	keySize := cfg.KeySize
	if keySize == 0 {
		keySize = defaultKeySize
	}
	if keySize != defaultKeySize {
		return nil, fmt.Errorf("%w: key size must be %d bytes", ErrInvalid, defaultKeySize)
	}
	provider := &FileProvider{
		path: path, now: now, retention: retention, keySize: keySize,
		keys: make(map[string]Key),
	}
	raw, err := os.ReadFile(path)
	if err == nil {
		if err := provider.load(raw); err != nil {
			return nil, err
		}
		return provider, nil
	}
	if !os.IsNotExist(err) {
		return nil, fmt.Errorf("%w: cannot read key file", ErrInvalidFile)
	}
	initialID := strings.TrimSpace(cfg.InitialKeyID)
	if initialID == "" {
		initialID = "key-" + randomID()
	}
	if err := provider.addActive(initialID); err != nil {
		return nil, err
	}
	if err := provider.save(); err != nil {
		return nil, err
	}
	return provider, nil
}

func randomID() string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b[:])
}

func randomMaterial(size int) ([]byte, error) {
	material := make([]byte, size)
	if _, err := rand.Read(material); err != nil {
		return nil, err
	}
	return material, nil
}

func (p *FileProvider) currentTime() time.Time { return p.now().UTC() }

func (p *FileProvider) addActive(id string) error {
	if id == "" {
		return fmt.Errorf("%w: key id is required", ErrInvalid)
	}
	if _, exists := p.keys[id]; exists {
		return fmt.Errorf("%w: key id already exists", ErrInvalid)
	}
	material, err := randomMaterial(p.keySize)
	if err != nil {
		return err
	}
	p.keys[id] = Key{
		ID: id, State: StateActive, Material: material,
		CreatedAt: p.currentTime(),
	}
	p.active = id
	return nil
}

func (p *FileProvider) load(raw []byte) error {
	var data fileData
	if err := json.Unmarshal(raw, &data); err != nil {
		return fmt.Errorf("%w: malformed key file", ErrInvalidFile)
	}
	if len(data.Keys) == 0 || strings.TrimSpace(data.ActiveKeyID) == "" {
		return fmt.Errorf("%w: key file has no active key", ErrInvalidFile)
	}
	p.keys = make(map[string]Key, len(data.Keys))
	for _, record := range data.Keys {
		id := strings.TrimSpace(record.ID)
		if id == "" {
			return fmt.Errorf("%w: missing key id", ErrInvalidFile)
		}
		if _, exists := p.keys[id]; exists {
			return fmt.Errorf("%w: duplicate key id", ErrInvalidFile)
		}
		material, err := base64.StdEncoding.DecodeString(record.Material)
		if err != nil || len(material) != p.keySize {
			return fmt.Errorf("%w: invalid key material", ErrInvalidFile)
		}
		if record.State != StateActive && record.State != StateRetired {
			return fmt.Errorf("%w: unknown key state", ErrInvalidFile)
		}
		p.keys[id] = Key{
			ID: id, State: record.State, Material: material,
			CreatedAt: record.CreatedAt.UTC(), RetiredAt: record.RetiredAt, ExpiresAt: record.ExpiresAt,
		}
	}
	if _, ok := p.keys[data.ActiveKeyID]; !ok {
		return fmt.Errorf("%w: active key id is missing", ErrInvalidFile)
	}
	p.active = data.ActiveKeyID
	for id, key := range p.keys {
		if id == p.active && key.State != StateActive {
			return fmt.Errorf("%w: active key is not active", ErrInvalidFile)
		}
		if id != p.active && key.State == StateActive {
			return fmt.Errorf("%w: more than one active key", ErrInvalidFile)
		}
	}
	return nil
}

func (p *FileProvider) save() error {
	dir := filepath.Dir(p.path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return fmt.Errorf("%w: cannot create key directory", ErrInvalidFile)
	}
	data := fileData{ActiveKeyID: p.active, Keys: make([]fileRecord, 0, len(p.keys))}
	for _, key := range p.keys {
		data.Keys = append(data.Keys, fileRecord{
			ID: key.ID, State: key.State,
			Material:  base64.StdEncoding.EncodeToString(key.Material),
			CreatedAt: key.CreatedAt, RetiredAt: key.RetiredAt, ExpiresAt: key.ExpiresAt,
		})
	}
	sort.Slice(data.Keys, func(i, j int) bool { return data.Keys[i].ID < data.Keys[j].ID })
	raw, err := json.MarshalIndent(data, "", "  ")
	if err != nil {
		return fmt.Errorf("%w: cannot encode key file", ErrInvalidFile)
	}
	tmp, err := os.CreateTemp(dir, ".keys-*.tmp")
	if err != nil {
		return fmt.Errorf("%w: cannot write key file", ErrInvalidFile)
	}
	tmpName := tmp.Name()
	cleanup := func() {
		_ = tmp.Close()
		_ = os.Remove(tmpName)
	}
	if err := tmp.Chmod(0o600); err != nil {
		cleanup()
		return fmt.Errorf("%w: cannot protect key file", ErrInvalidFile)
	}
	if _, err := tmp.Write(raw); err != nil {
		cleanup()
		return fmt.Errorf("%w: cannot write key file", ErrInvalidFile)
	}
	if err := tmp.Sync(); err != nil {
		cleanup()
		return fmt.Errorf("%w: cannot flush key file", ErrInvalidFile)
	}
	if err := tmp.Close(); err != nil {
		_ = os.Remove(tmpName)
		return fmt.Errorf("%w: cannot close key file", ErrInvalidFile)
	}
	if err := os.Rename(tmpName, p.path); err != nil {
		_ = os.Remove(tmpName)
		return fmt.Errorf("%w: cannot replace key file", ErrInvalidFile)
	}
	return nil
}

// Active returns the current key used for new tokens.
func (p *FileProvider) Active(ctx context.Context) (Key, error) {
	if err := ctx.Err(); err != nil {
		return Key{}, err
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	key, ok := p.keys[p.active]
	if !ok || key.State != StateActive {
		return Key{}, ErrNoActive
	}
	return cloneKey(key), nil
}

// ByID opens a key by id. A retired key opens until its expiry.
func (p *FileProvider) ByID(ctx context.Context, id string) (Key, error) {
	if err := ctx.Err(); err != nil {
		return Key{}, err
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	key, ok := p.keys[strings.TrimSpace(id)]
	if !ok {
		return Key{}, ErrNotFound
	}
	if key.State == StateRetired && key.ExpiresAt != nil && !p.currentTime().Before(*key.ExpiresAt) {
		return Key{}, ErrExpired
	}
	return cloneKey(key), nil
}

// Rotate creates a new active key and retires the previous active key for
// lifetime (or the configured retention when lifetime is not positive).
func (p *FileProvider) Rotate(ctx context.Context, newKeyID string, lifetime time.Duration) (Key, error) {
	if err := ctx.Err(); err != nil {
		return Key{}, err
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if lifetime <= 0 {
		lifetime = p.retention
	}
	id := strings.TrimSpace(newKeyID)
	if id == "" {
		id = "key-" + randomID()
	}
	if _, exists := p.keys[id]; exists {
		return Key{}, fmt.Errorf("%w: key id already exists", ErrInvalid)
	}
	now := p.currentTime()
	previousActive := p.active
	previousKey, hadPrevious := p.keys[previousActive]
	if hadPrevious {
		old := previousKey
		old.State = StateRetired
		old.RetiredAt = &now
		expires := now.Add(lifetime)
		old.ExpiresAt = &expires
		p.keys[old.ID] = old
	}
	restore := func() {
		delete(p.keys, id)
		p.active = previousActive
		if hadPrevious {
			p.keys[previousActive] = previousKey
		}
	}
	if err := p.addActive(id); err != nil {
		restore()
		return Key{}, err
	}
	if err := p.save(); err != nil {
		restore()
		return Key{}, err
	}
	return cloneKey(p.keys[id]), nil
}

// List returns log-safe key metadata sorted by creation time and id.
func (p *FileProvider) List(ctx context.Context) ([]KeyInfo, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	out := make([]KeyInfo, 0, len(p.keys))
	for _, key := range p.keys {
		out = append(out, infoFor(key))
	}
	sort.Slice(out, func(i, j int) bool {
		if !out[i].CreatedAt.Equal(out[j].CreatedAt) {
			return out[i].CreatedAt.Before(out[j].CreatedAt)
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

var _ KeyProvider = (*FileProvider)(nil)

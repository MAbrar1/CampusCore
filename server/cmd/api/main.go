// CampusCore cloud API. Business routes are added behind httpx.Chain with a real
// Authenticator, tenant policy, idempotency and audit; until adapters are registered
// /readyz stays 503 so the service is never advertised as ready prematurely.
package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"strconv"
	"strings"

	"campuscore/server/internal/academics"
	"campuscore/server/internal/admissions"
	"campuscore/server/internal/ai"
	"campuscore/server/internal/aigateway"
	oldsemantic "campuscore/server/internal/aigovsemantic"
	"campuscore/server/internal/attendance"
	"campuscore/server/internal/audit"
	"campuscore/server/internal/branch"
	"campuscore/server/internal/brand"
	"campuscore/server/internal/consent"
	"campuscore/server/internal/consoleapi"
	"campuscore/server/internal/cost"
	"campuscore/server/internal/crashreport"
	"campuscore/server/internal/credential"
	setupstudio "campuscore/server/internal/customisation_studio"
	"campuscore/server/internal/desktop_workspace"
	"campuscore/server/internal/device"
	"campuscore/server/internal/entitlement"
	"campuscore/server/internal/exam"
	"campuscore/server/internal/fees"
	defaulterapi "campuscore/server/internal/fees_accounts_and_cash"
	"campuscore/server/internal/gate"
	"campuscore/server/internal/go-live"
	"campuscore/server/internal/hostel"
	"campuscore/server/internal/httpx"
	"campuscore/server/internal/identity"
	"campuscore/server/internal/imports"
	"campuscore/server/internal/ledger"
	"campuscore/server/internal/library"
	"campuscore/server/internal/lifecycle"
	"campuscore/server/internal/mail"
	"campuscore/server/internal/multi-branch"
	"campuscore/server/internal/notify"
	offlineplatform "campuscore/server/internal/offline_platform_layer"
	"campuscore/server/internal/ownerdraw"
	"campuscore/server/internal/parent"
	"campuscore/server/internal/payroll"
	"campuscore/server/internal/principal"
	"campuscore/server/internal/public"
	"campuscore/server/internal/quran"
	"campuscore/server/internal/receiptblock"
	"campuscore/server/internal/release"
	"campuscore/server/internal/safety"
	"campuscore/server/internal/semantic"
	"campuscore/server/internal/serve"
	"campuscore/server/internal/staff"
	"campuscore/server/internal/stores"
	"campuscore/server/internal/students"
	"campuscore/server/internal/support"
	syncapi "campuscore/server/internal/sync"
	"campuscore/server/internal/teacher"
	"campuscore/server/internal/tenant"
	"campuscore/server/internal/timetable"
	"campuscore/server/internal/transport"
	"campuscore/server/internal/trial"
	"campuscore/server/internal/vault"
	"campuscore/server/internal/workload"
)

const (
	serviceName  = "campuscore-api"
	defaultAddr  = "127.0.0.1:8080"
	maxBodyBytes = 1 << 20 // 1 MiB
)

// Version is injected with -ldflags "-X main.Version=...".
var Version = "dev"

type metaResponse struct {
	Service string `json:"service"`
	Version string `json:"version"`
}

func main() {
	log := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if err := run(log); err != nil {
		log.Error("server stopped", "error", err)
		os.Exit(1)
	}
}

func buildAuthenticator(log *slog.Logger) httpx.Authenticator {
	issuer := strings.TrimSpace(os.Getenv("CAMPUSCORE_OIDC_ISSUER"))
	if issuer == "" {
		log.Warn("oidc authenticator disabled; running without bearer auth")
		return nil
	}

	audience := strings.TrimSpace(os.Getenv("CAMPUSCORE_OIDC_AUDIENCE"))
	jwksURL := strings.TrimSpace(os.Getenv("CAMPUSCORE_OIDC_JWKS_URL"))

	auth := identity.NewOIDC(identity.Config{
		Issuer:   issuer,
		Audience: audience,
		JWKSURL:  jwksURL,
	})
	log.Info("oidc authenticator enabled", "issuer", issuer, "audience_configured", audience != "")
	return auth
}

// buildMailer selects the transactional provider. Without a full configuration the
// log-only sender is used, so a missing key is visible and never pretends to deliver.
func buildMailer(log *slog.Logger) mail.Sender {
	sender, err := mail.NewHTTPSender(mail.HTTPConfig{
		Endpoint: strings.TrimSpace(os.Getenv("CAMPUSCORE_MAIL_ENDPOINT")),
		APIKey:   strings.TrimSpace(os.Getenv("CAMPUSCORE_MAIL_API_KEY")),
		From:     strings.TrimSpace(os.Getenv("CAMPUSCORE_MAIL_FROM")),
		ReplyTo:  strings.TrimSpace(os.Getenv("CAMPUSCORE_MAIL_REPLY_TO")),
	})
	if err != nil {
		log.Warn("mail provider not configured; invitations will be logged, not delivered", "error", err)
		return mail.NewLogSender(log)
	}
	log.Info("mail provider configured")
	return sender
}

// buildCostAPI mounts the platform cost and usage routes (FAM-19).
func buildCostAPI(log *slog.Logger) (*cost.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := cost.NewPostgresStore(dbURL)
	if err != nil {
		return nil, err
	}
	auditStore, err := audit.NewPostgres(dbURL, "platform")
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	svc, err := cost.NewService(store, auditStore)
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	return cost.NewServer(svc, log)
}

// buildConsoleAPI mounts the Super Admin routes when a database is configured.
func buildConsoleAPI(log *slog.Logger) (http.Handler, error) {
	dbURL := strings.TrimSpace(os.Getenv("CAMPUSCORE_DATABASE_URL"))
	if dbURL == "" {
		dbURL = strings.TrimSpace(os.Getenv("DATABASE_URL"))
	}
	if dbURL == "" {
		return nil, nil
	}
	acceptURL := strings.TrimSpace(os.Getenv("CAMPUSCORE_INVITE_ACCEPT_URL"))
	if acceptURL == "" {
		return nil, nil
	}

	auditStore, err := audit.NewPostgres(dbURL, "platform")
	if err != nil {
		return nil, err
	}
	tenantStore, err := tenant.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	inviteStore, err := tenant.NewPostgresInviteStore(dbURL)
	if err != nil {
		return nil, err
	}
	branchStore, err := branch.NewPostgresStore(dbURL)
	if err != nil {
		return nil, err
	}

	crashPolicies, err := crashreport.NewPostgresPolicyStore(dbURL)
	if err != nil {
		return nil, err
	}
	srv, err := consoleapi.New(consoleapi.Config{
		Tenants:       &tenant.Service{Store: tenantStore, Auditor: auditStore, Logger: log},
		Invites:       &tenant.InviteService{Invites: inviteStore, Auditor: auditStore, Logger: log},
		Branches:      &branch.Service{Store: branchStore, Quota: branchStore, Auditor: auditStore, Logger: log},
		CrashPolicies: crashPolicies,
		Auditor:       auditStore,
		Mail:          buildMailer(log),
		AcceptURL:     acceptURL,
		Logger:        log,
	})
	if err != nil {
		return nil, err
	}
	return srv.Handler(), nil
}

// buildTrialAPI mounts the platform trial routes when a database is configured. The
// routes are more specific than the console API's "/v1/" subtree, so the same mux serves
// both without either package knowing about the other.
func databaseURL() string {
	dbURL := strings.TrimSpace(os.Getenv("CAMPUSCORE_DATABASE_URL"))
	if dbURL == "" {
		dbURL = strings.TrimSpace(os.Getenv("DATABASE_URL"))
	}
	return dbURL
}

func buildTrialAPI(log *slog.Logger, ents *entitlement.Service) (*trial.Server, *trial.Service, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil, nil
	}
	store, err := trial.NewPostgresStore(dbURL)
	if err != nil {
		return nil, nil, err
	}
	svc, err := trial.NewService(store, nil)
	if err != nil {
		return nil, nil, err
	}
	svc.Logger = log
	if ents != nil && ents.Signer != nil {
		svc.Entitlements = ents
	} else {
		log.Warn("trial starts will not publish an entitlement snapshot; set CAMPUSCORE_ENTITLEMENT_SIGNING_KEY")
	}
	srv, err := trial.NewServer(svc, log)
	if err != nil {
		return nil, nil, err
	}
	return srv, svc, nil
}

// buildDeviceAPI mounts enrolment, lease issuance and revocation. Leases need the
// platform signing key; without it the routes still answer, but issuance reports 503.
func buildDeviceAPI(log *slog.Logger, ents *entitlement.Service, trials *trial.Service) (*device.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := device.NewPostgresStore(dbURL)
	if err != nil {
		return nil, err
	}
	svc := &device.Service{
		Store:           store,
		Entitlements:    ents,
		Trials:          trials,
		KeyID:           strings.TrimSpace(os.Getenv("CAMPUSCORE_LEASE_KEY_ID")),
		MaxOfflineHours: envInt("CAMPUSCORE_LEASE_MAX_OFFLINE_HOURS"),
		Logger:          log,
	}
	if raw := strings.TrimSpace(os.Getenv("CAMPUSCORE_LEASE_SIGNING_KEY")); raw != "" {
		key, kerr := decodeLeaseKey(raw)
		if kerr != nil {
			return nil, kerr
		}
		svc.SigningKey = key
	} else {
		log.Warn("lease signing key not set; devices can be enrolled but no lease can be issued")
	}
	return device.NewServer(svc, log)
}

// buildCrashReportAPI mounts opt-in crash upload and policy routes when a report
// directory is configured. School policy is read per tenant from
// platform.crash_report_policies; no global policy environment flags exist.
func buildCrashReportAPI(log *slog.Logger) (*crashreport.Server, error) {
	dir := strings.TrimSpace(os.Getenv("CAMPUSCORE_CRASH_REPORT_DIR"))
	if dir == "" {
		return nil, nil
	}
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, fmt.Errorf("crash report routes need CAMPUSCORE_DATABASE_URL for tenant policy")
	}
	store, err := crashreport.NewFileStore(dir)
	if err != nil {
		return nil, err
	}
	policy, err := crashreport.NewPostgresPolicyStore(dbURL)
	if err != nil {
		return nil, err
	}
	return crashreport.NewServer(store, policy, log)
}

// buildReleaseAPI mounts the release and update center.
func buildReleaseAPI(log *slog.Logger) (*release.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := release.NewPostgresStore(dbURL)
	if err != nil {
		return nil, err
	}
	pub := strings.TrimSpace(os.Getenv("CAMPUSCORE_RELEASE_SIGNING_PUBLIC_KEY"))
	var key ed25519.PublicKey
	if pub != "" {
		b, err := hex.DecodeString(pub)
		if err != nil || len(b) != ed25519.PublicKeySize {
			return nil, fmt.Errorf("release: invalid CAMPUSCORE_RELEASE_SIGNING_PUBLIC_KEY")
		}
		key = ed25519.PublicKey(b)
	}
	return release.NewServer(&release.Service{Store: store, SigningPublicKey: key, Log: log}, log)
}

// buildSyncAPI mounts POST /v1/sync/push. Receipts need a signing key; without one the
// route still answers every request with 503 instead of returning an unsigned receipt.
func buildSyncAPI(log *slog.Logger) (*syncapi.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := syncapi.NewPostgresStore(dbURL)
	if err != nil {
		return nil, err
	}
	// An accepted payment is posted to the tenant ledger in the same transaction
	// as its inbox row, so expected cash for a close can be summed from the server.
	store.Effects = syncapi.PaymentLedger{}
	log.Info("accepted fee payments are posted to the tenant ledger")
	var signer syncapi.ReceiptSigner
	if key := strings.TrimSpace(os.Getenv("CAMPUSCORE_RECEIPT_SIGNING_KEY")); key != "" {
		hmacSigner, serr := syncapi.NewHMACSigner(strings.TrimSpace(os.Getenv("CAMPUSCORE_RECEIPT_KEY_ID")), []byte(key))
		if serr != nil {
			return nil, serr
		}
		signer = hmacSigner
	} else {
		log.Warn("receipt signing key not set; sync push will answer 503")
	}
	return syncapi.NewServer(store, signer, log)
}

// buildReceiptBlockAPI mounts POST /v1/sync/receipt-blocks. A device prints receipts
// from a signed block, so without a signing key the route answers 503 instead of
// issuing numbers the device cannot trust.
func buildReceiptBlockAPI(log *slog.Logger, setup *setupstudio.Service) (*receiptblock.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := receiptblock.NewPostgresStore(dbURL)
	if err != nil {
		return nil, err
	}
	var signer receiptblock.Signer
	// A separate key from the sync push receipt: a block signature must never be
	// reusable as an operation acknowledgement. ed25519 is preferred because a
	// device can verify it; an HMAC key cannot be shown to a device without
	// letting the device forge blocks.
	keyID := strings.TrimSpace(os.Getenv("CAMPUSCORE_RECEIPT_BLOCK_KEY_ID"))
	if raw := strings.TrimSpace(os.Getenv("CAMPUSCORE_RECEIPT_BLOCK_ED25519_KEY")); raw != "" {
		key, kerr := decodeEd25519Key(raw)
		if kerr != nil {
			return nil, fmt.Errorf("receipt block ed25519 key: %w", kerr)
		}
		signer, err = receiptblock.NewEd25519Signer(keyID, key)
		if err != nil {
			return nil, err
		}
		log.Info("receipt blocks are signed with ed25519; devices can verify them")
	} else if raw := strings.TrimSpace(os.Getenv("CAMPUSCORE_RECEIPT_BLOCK_SIGNING_KEY")); raw != "" {
		hmacSigner, serr := receiptblock.NewHMACSigner(keyID, []byte(raw))
		if serr != nil {
			return nil, serr
		}
		signer = hmacSigner
		log.Warn("receipt blocks are signed with HMAC; a device cannot verify them, so set CAMPUSCORE_RECEIPT_BLOCK_ED25519_KEY")
	} else {
		log.Warn("receipt signing key not set; receipt blocks cannot be issued")
	}
	svc := &receiptblock.Service{Store: store, Signer: signer}
	if setup != nil {
		svc.Numbering = setup
		svc.Setup = setup
	}
	return receiptblock.NewServer(svc, log)
}

// buildFeesAPI mounts the fee voucher and reversal routes. The reversal approval
// limit is server policy from the environment, so a client cannot lower it to skip
// the second approver.
func buildFeesAPI(log *slog.Logger, setup *setupstudio.Service) (*fees.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := fees.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	limit := int64(envInt("CAMPUSCORE_REVERSAL_APPROVAL_LIMIT_MINOR"))
	if limit <= 0 {
		// Fail closed: without a configured limit every reversal needs a second
		// approver, and the operator should know why.
		log.Warn("reversal approval limit not set; every reversal needs a second approver")
	}
	reversals := &fees.ReversalService{
		Store:              store,
		ApprovalLimitMinor: limit,
	}
	srv, err := fees.NewServer(store, reversals, log)
	if err != nil {
		return nil, err
	}
	if setup != nil {
		srv.Numbers = setup
		srv.Setup = setup
	}
	voids := &fees.VoidService{
		Store:  fees.NewAuditVoidStore(store),
		Ledger: store,
		Policy: fees.VoidPolicy{
			OwnerApprovalOnly: strings.TrimSpace(os.Getenv("CAMPUSCORE_VOID_OWNER_APPROVAL_ONLY")) == "1",
		},
	}
	srv.Voids = fees.NewVoidServer(voids, log)
	return srv, nil
}

// buildCashAPI mounts the cash-day close and handover routes. Expected cash comes
// from the tenant ledger, never from the request body.
func buildCashAPI(log *slog.Logger) (*fees.CashServer, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := fees.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return fees.NewCashServer(store, log)
}

// buildDesktopWorkspaceAPI mounts the DW-04 prioritized first-sync route.
func buildDesktopWorkspaceAPI(log *slog.Logger) (*desktopworkspace.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := desktopworkspace.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return desktopworkspace.NewServer(store, log)
}

// buildDefaulterAPI mounts the C-09 defaulter ageing, reminder ladder and
// promise-to-pay routes. It shares no tables with the fee ledger writer; it
// only reads open balances and appends its own events.
func buildDefaulterAPI(log *slog.Logger) (*defaulterapi.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := defaulterapi.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return defaulterapi.NewServer(store, log)
}

// buildGateKeyring reads the paired AEAD and Ed25519 keys used to verify gate
// credentials. It returns nil when neither key is set, so the gate routes can
// still mount and fail closed with 503.
func buildGateKeyring() (*credential.Keyring, error) {
	aeadRaw := strings.TrimSpace(os.Getenv("CAMPUSCORE_CREDENTIAL_AEAD_KEY"))
	signingRaw := strings.TrimSpace(os.Getenv("CAMPUSCORE_CREDENTIAL_SIGNING_KEY"))
	if aeadRaw == "" && signingRaw == "" {
		return nil, nil
	}
	if aeadRaw == "" || signingRaw == "" {
		return nil, fmt.Errorf("credential gate keys: set both CAMPUSCORE_CREDENTIAL_AEAD_KEY and CAMPUSCORE_CREDENTIAL_SIGNING_KEY")
	}
	aead, err := base64.StdEncoding.DecodeString(aeadRaw)
	if err != nil {
		if aead, err = base64.RawURLEncoding.DecodeString(aeadRaw); err != nil {
			return nil, fmt.Errorf("credential gate keys: AEAD key must be base64-encoded")
		}
	}
	if len(aead) != 32 {
		return nil, fmt.Errorf("credential gate keys: AEAD key must be 32 bytes after decoding, got %d", len(aead))
	}
	priv, err := decodeEd25519Key(signingRaw)
	if err != nil {
		return nil, fmt.Errorf("credential gate keys: %w", err)
	}
	keyID := strings.TrimSpace(os.Getenv("CAMPUSCORE_CREDENTIAL_KEY_ID"))
	if keyID == "" {
		keyID = "k1"
	}
	ring := credential.NewKeyring()
	if err := ring.AddAEADKey(keyID, aead); err != nil {
		return nil, err
	}
	if err := ring.AddSigner(keyID, priv); err != nil {
		return nil, err
	}
	ring.Active = keyID
	return ring, nil
}

// buildGateAPI mounts gate scan, collector list and pickup routes with the
// PostgreSQL store. Without credential keys the routes stay mounted and fail
// closed for credential checks.
func buildGateAPI(log *slog.Logger) (*gate.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := gate.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	ring, err := buildGateKeyring()
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	if ring == nil && log != nil {
		log.Warn("credential keys not set; gate routes will refuse credential checks")
	}
	audience := strings.TrimSpace(os.Getenv("CAMPUSCORE_GATE_AUDIENCE"))
	if audience == "" {
		audience = "gate"
	}
	srv, err := gate.NewServer(store, ring, audience, log)
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	return srv, nil
}

// buildBrandAPI mounts the tenant brand version, contrast gate and rollback
// routes with the PostgreSQL store.
func buildBrandAPI(log *slog.Logger) (*brand.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := brand.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return brand.NewServer(store, log)
}

// buildAdmissionsAPI mounts the admissions pipeline routes (FAM-01).
func buildAdmissionsAPI(log *slog.Logger) (*admissions.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := admissions.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return admissions.NewServer(store, log)
}

// buildAcademicsAPI mounts the academics family routes (FAM-03).
func buildAcademicsAPI(log *slog.Logger) (*academics.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := academics.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return academics.NewServer(store, log)
}

// buildTimetableAPI mounts the timetable and academic calendar routes (FAM-04).
// When the notify service is configured, assessment and closure notices are
// dispatched to linked guardians with stable per-recipient operation ids.
func buildTimetableAPI(log *slog.Logger, notifyService *notify.Service) (*timetable.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := timetable.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	server, err := timetable.NewServer(store, log)
	if err != nil {
		return nil, err
	}
	if notifyService != nil {
		server.UseNotices(notifyService)
	}
	return server, nil
}

// buildQuranAPI mounts the Quran and Hifz progress routes (FAM-06).
func buildQuranAPI(log *slog.Logger) (*quran.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := quran.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return quran.NewServer(store, log)
}

// buildStaffAPI mounts the staff records and leave routes (FAM-07).
func buildStaffAPI(log *slog.Logger) (*staff.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := staff.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	server, err := staff.NewServer(store, log)
	if err != nil {
		return nil, err
	}
	raw := strings.TrimSpace(os.Getenv("CAMPUSCORE_STAFF_VAULT_KEY"))
	key, err := staff.NewVaultKey(raw)
	if err != nil {
		return nil, err
	}
	server.Service.VaultKey = key
	if raw == "" {
		log.Warn("staff vault key is not set; encrypted documents use a per-process key")
	}
	return server, nil
}

// buildPayrollAPI mounts the payroll core routes (FAM-09).
func buildPayrollAPI(log *slog.Logger) (*payroll.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := payroll.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return payroll.NewServer(store, log)
}

// buildTransportAPI mounts the transport routes, tracking and boarding routes (FAM-10).
func buildTransportAPI(log *slog.Logger) (*transport.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := transport.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return transport.NewServer(store, log)
}

// buildLibraryAPI mounts the library circulation and visitor routes (FAM-12).
func buildLibraryAPI(log *slog.Logger) (*library.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := library.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return library.NewServer(store, log)
}

// buildSafetyAPI mounts the safety and wellbeing routes (FAM-13).
func buildSafetyAPI(log *slog.Logger) (*safety.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := safety.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return safety.NewServer(store, log)
}

// buildConsentAPI mounts the consent registry, request desk, policy library and
// legal pack routes (FAM-14).
func buildConsentAPI(log *slog.Logger) (*consent.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := consent.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return consent.NewServer(store, log)
}

// buildPrincipalAPI mounts the principal and owner dashboard routes (FAM-15).
func buildPrincipalAPI(log *slog.Logger) (*principal.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := principal.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return principal.NewServer(store, log)
}

// buildPublicAPI mounts the public website management and anonymous public site
// routes (FAM-16).
func buildPublicAPI(log *slog.Logger) (*public.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := public.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return public.NewServer(store, log)
}

// buildAIAPI mounts the AI gateway and safeguards routes (FAM-17) and the
// read-only semantic query route (FAM-23).
func buildAIAPI(log *slog.Logger) (*ai.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := ai.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	srv, err := ai.NewServer(store, log)
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	executor, err := semantic.NewPostgres(dbURL)
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	srv.Planner = &semantic.Planner{Executor: executor}
	return srv, nil
}

// buildCopilotAPI mounts the governed copilot routes (FAM-23). The copilot
// reuses the AI gateway safeguards for its kill switch, budget and fallback
// level, so it is only mounted together with the AI service.
func buildCopilotAPI(log *slog.Logger, governance aigateway.Governance) (*aigateway.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := aigateway.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	sem, err := oldsemantic.NewPostgres(dbURL)
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	service := &aigateway.Service{
		Store:      store,
		Semantic:   &oldsemantic.Layer{Store: sem},
		Governance: governance,
	}
	return aigateway.NewServer(service, log)
}

// buildOwnerDrawAPI mounts the private vault ciphertext routes and the owner
// draw bridge (FAM-24). Vault rows are readable only by their owner user id.
func buildOwnerDrawAPI(log *slog.Logger) (*ownerdraw.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := ownerdraw.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	vaultStore, err := vault.NewPostgres(dbURL)
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	securityStore, err := ownerdraw.NewSecurityPostgres(dbURL)
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	service := &ownerdraw.Service{Store: store, Vault: vaultStore}
	srv, err := ownerdraw.NewServer(service, vaultStore, log)
	if err != nil {
		_ = store.Close()
		return nil, err
	}
	srv.Security = securityStore
	return srv, nil
}

// buildLifecycleAPI mounts the lifecycle, graduation and retention routes (FAM-18).
func buildLifecycleAPI(log *slog.Logger) (*lifecycle.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := lifecycle.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return lifecycle.NewServer(store, log)
}

// buildMultiBranchAPI mounts the group dashboard, student transfer,
// inter-branch ledger and group fee structure routes (FAM-20).
func buildMultiBranchAPI(log *slog.Logger) (*multibranch.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := multibranch.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return multibranch.NewServer(store, log)
}

// buildOfflinePlatformAPI mounts the OF-03 tier registry, OF-08 OCR
// confirmations and OF-15 self-test report routes.
func buildOfflinePlatformAPI(log *slog.Logger) (*offlineplatform.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := offlineplatform.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return offlineplatform.NewServer(store, log)
}

// buildHostelAPI mounts the hostel room, roll-call and pass routes (FAM-21).
func buildHostelAPI(log *slog.Logger) (*hostel.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := hostel.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return hostel.NewServer(store, log)
}

// buildSetupReadinessAPI mounts the T-19 guided setup readiness meter routes.
func buildSetupReadinessAPI(log *slog.Logger) (*setupstudio.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := setupstudio.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return setupstudio.NewServer(store, log)
}

// buildGoLiveAPI mounts the go-live readiness and parallel-run routes (FAM-22).
// It reads the T-19 setup readiness meter and does not mount without it.
func buildGoLiveAPI(log *slog.Logger, readiness *setupstudio.Service) (*golive.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	if readiness == nil {
		return nil, fmt.Errorf("go-live: setup readiness is not available")
	}
	store, err := golive.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return golive.NewServer(store, readiness, log)
}

// buildStoresAPI mounts the stores, uniform and canteen routes (FAM-11).
func buildStoresAPI(log *slog.Logger) (*stores.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := stores.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return stores.NewServer(store, log)
}

// buildWorkloadAPI mounts the workload, substitution and duty roster routes (FAM-08).
func buildWorkloadAPI(log *slog.Logger) (*workload.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := workload.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return workload.NewServer(store, log)
}

// buildExamAPI mounts the exam operations and integrity routes (FAM-05).
// Papers are encrypted with CAMPUSCORE_EXAM_VAULT_KEY; without a key the
// server uses a per-process random key and warns that paper vault access will
// fail after a restart.
func buildExamAPI(log *slog.Logger) (*exam.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := exam.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	server, err := exam.NewServer(store, log)
	if err != nil {
		return nil, err
	}
	raw := strings.TrimSpace(os.Getenv("CAMPUSCORE_EXAM_VAULT_KEY"))
	key, err := exam.NewVaultKey(raw)
	if err != nil {
		return nil, err
	}
	server.Service.VaultKey = key
	if raw == "" {
		log.Warn("exam vault key not set; papers saved now cannot be opened after restart")
	}
	return server, nil
}

// buildStudentsAPI mounts the student record and identity review routes.
func buildStudentsAPI(log *slog.Logger, setup *setupstudio.Service) (*students.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := students.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	srv, err := students.NewServer(store, log)
	if err != nil {
		return nil, err
	}
	if setup != nil {
		srv.Service.AdmissionNumbers = setup
	}
	return srv, nil
}

// buildImportsAPI mounts the student bulk import preview and commit routes.
func buildImportsAPI(log *slog.Logger) (*imports.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := imports.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return imports.NewServer(store, log)
}

// buildAttendanceAPI mounts the attendance mark and register routes.
func buildAttendanceAPI(log *slog.Logger) (*attendance.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := attendance.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return attendance.NewServer(store, log)
}

// buildTeacherAPI mounts the teacher today view and marks revision routes.
func buildTeacherAPI(log *slog.Logger) (*teacher.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := teacher.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return teacher.NewServer(store, log)
}

// buildNotifyAPI mounts the notice dispatch, meter and reconcile routes. The
// PostgreSQL store keeps dispatches, monthly spend and reconciliation across a
// restart. In-app is always mounted; paid channels use HTTP adapters when their
// endpoint and reconcile URL are set. Caps and unit costs come from the
// environment.
func buildNotifyAPI(log *slog.Logger) (*notify.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := notify.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	providers := map[notify.Channel]notify.Provider{
		notify.ChannelInApp: notify.NewInAppProvider(),
	}
	for _, channel := range []notify.Channel{notify.ChannelPush, notify.ChannelWhatsApp, notify.ChannelSMS} {
		prefix := "CAMPUSCORE_NOTIFY_" + strings.ToUpper(string(channel))
		endpoint := strings.TrimSpace(os.Getenv(prefix + "_ENDPOINT"))
		reconcileURL := strings.TrimSpace(os.Getenv(prefix + "_RECONCILE_URL"))
		if endpoint == "" && reconcileURL == "" {
			continue
		}
		provider, err := notify.NewHTTPProvider(notify.HTTPConfig{
			Channel: channel, SendURL: endpoint, ReconcileURL: reconcileURL,
			APIKey: strings.TrimSpace(os.Getenv(prefix + "_API_KEY")),
		})
		if err != nil {
			return nil, fmt.Errorf("notify %s provider: %w", channel, err)
		}
		providers[channel] = provider
	}
	service, err := notify.NewService(store, providers, notify.Config{
		Currency: strings.TrimSpace(os.Getenv("CAMPUSCORE_NOTIFY_CURRENCY")),
		MonthlyCaps: map[notify.Channel]int64{
			notify.ChannelPush:     int64(envInt("CAMPUSCORE_NOTIFY_CAP_PUSH_MINOR")),
			notify.ChannelWhatsApp: int64(envInt("CAMPUSCORE_NOTIFY_CAP_WHATSAPP_MINOR")),
			notify.ChannelSMS:      int64(envInt("CAMPUSCORE_NOTIFY_CAP_SMS_MINOR")),
		},
		UnitCosts: map[notify.Channel]int64{
			notify.ChannelPush:     int64(envInt("CAMPUSCORE_NOTIFY_COST_PUSH_MINOR")),
			notify.ChannelWhatsApp: int64(envInt("CAMPUSCORE_NOTIFY_COST_WHATSAPP_MINOR")),
			notify.ChannelSMS:      int64(envInt("CAMPUSCORE_NOTIFY_COST_SMS_MINOR")),
		},
	})
	if err != nil {
		return nil, err
	}
	if log != nil && len(providers) == 1 {
		log.Warn("paid notification providers are not configured; only in-app notices can send")
	}
	return notify.NewServer(service, log)
}

// buildParentAPI mounts the parent activation and child home routes.
func buildParentAPI(log *slog.Logger) (*parent.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := parent.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return parent.NewServer(store, log)
}

// buildLedgerAPI mounts the journal and balance routes.
func buildLedgerAPI(log *slog.Logger) (*ledger.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := ledger.NewPostgres(dbURL)
	if err != nil {
		return nil, err
	}
	return ledger.NewServer(store, log)
}

// buildSupportAPI mounts just-in-time support access. Grants and the transparency log
// live in the platform schema and are written to the same audit chain as everything else.
func buildSupportAPI(log *slog.Logger) (*support.Server, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil
	}
	store, err := support.NewPostgresStore(dbURL)
	if err != nil {
		return nil, err
	}
	auditor, err := audit.NewPostgres(dbURL, "platform")
	if err != nil {
		return nil, err
	}
	return support.NewServer(&support.Service{Store: store, Audit: auditor, Log: log}, log)
}

// envInt reads a positive integer setting, or 0 when it is absent or invalid.
func envInt(name string) int {
	raw := strings.TrimSpace(os.Getenv(name))
	if raw == "" {
		return 0
	}
	value, err := strconv.Atoi(raw)
	if err != nil || value <= 0 {
		return 0
	}
	return value
}

// decodeEd25519Key accepts a base64 ed25519 private key (64 bytes) or its 32-byte
// seed, the same shape as the lease key.
func decodeEd25519Key(raw string) (ed25519.PrivateKey, error) {
	decoded, err := base64.StdEncoding.DecodeString(strings.TrimSpace(raw))
	if err != nil {
		if decoded, err = base64.RawURLEncoding.DecodeString(strings.TrimSpace(raw)); err != nil {
			return nil, fmt.Errorf("key must be base64-encoded")
		}
	}
	switch len(decoded) {
	case ed25519.PrivateKeySize:
		return ed25519.PrivateKey(decoded), nil
	case ed25519.SeedSize:
		return ed25519.NewKeyFromSeed(decoded), nil
	default:
		return nil, fmt.Errorf("key must be 32 or 64 bytes after decoding, got %d", len(decoded))
	}
}

// decodeLeaseKey accepts a base64 ed25519 private key (64 bytes) or its 32-byte seed.
func decodeLeaseKey(raw string) (ed25519.PrivateKey, error) {
	derived := false
	if decoded, err := base64.StdEncoding.DecodeString(raw); err == nil {
		raw = string(decoded)
		derived = true
	} else if decoded, uerr := base64.RawURLEncoding.DecodeString(raw); uerr == nil {
		raw = string(decoded)
		derived = true
	}
	if !derived {
		return nil, fmt.Errorf("lease signing key must be base64-encoded")
	}
	key := []byte(raw)
	switch len(key) {
	case ed25519.PrivateKeySize:
		return ed25519.PrivateKey(key), nil
	case ed25519.SeedSize:
		return ed25519.NewKeyFromSeed(key), nil
	default:
		return nil, fmt.Errorf("lease signing key must be 32 or 64 bytes after decoding, got %d", len(key))
	}
}

// buildEntitlementAPI mounts the plan/snapshot routes when a database is configured.
// Publishing needs CAMPUSCORE_ENTITLEMENT_SIGNING_KEY; without it reads and simulations
// still work but publishing honestly reports that it cannot sign.
func buildEntitlementAPI(log *slog.Logger) (*entitlement.Server, *entitlement.Service, error) {
	dbURL := databaseURL()
	if dbURL == "" {
		return nil, nil, nil
	}
	store, err := entitlement.NewPostgresStore(dbURL)
	if err != nil {
		return nil, nil, err
	}
	svc := &entitlement.Service{Store: store}
	if key := strings.TrimSpace(os.Getenv("CAMPUSCORE_ENTITLEMENT_SIGNING_KEY")); key != "" {
		svc.Signer = &entitlement.HMACSigner{Key: []byte(key)}
	} else {
		log.Warn("entitlement signing key not set; snapshots can be read and simulated but not published")
	}
	srv, err := entitlement.NewServer(svc, log)
	if err != nil {
		return nil, nil, err
	}
	return srv, svc, nil
}

func run(log *slog.Logger) error {
	if log == nil {
		log = slog.Default()
	}

	mux := http.NewServeMux()
	serve.Health(mux, serviceName, nil)

	var timetableAPI *timetable.Server
	var publicAPI *public.Server
	var lifecycleAPI *lifecycle.Server
	auth := buildAuthenticator(log)

	mux.HandleFunc("GET /v1/meta", func(w http.ResponseWriter, _ *http.Request) {
		payload := metaResponse{
			Service: serviceName,
			Version: Version,
		}
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusOK)
		_ = json.NewEncoder(w).Encode(payload)
	})

	var entSvc *entitlement.Service
	if entAPI, svc, err := buildEntitlementAPI(log); err != nil {
		log.Error("entitlement routes not mounted", "error", err)
	} else if entAPI != nil {
		entAPI.Mount(mux)
		entSvc = svc
		log.Info("entitlement routes mounted")
	}

	trialSrv, trialSvc, err := buildTrialAPI(log, entSvc)
	if err != nil {
		log.Error("trial routes not mounted", "error", err)
	} else if trialSrv != nil {
		trialSrv.Mount(mux)
		log.Info("trial routes mounted")
	}

	if releaseAPI, err := buildReleaseAPI(log); err != nil {
		log.Error("release routes not mounted", "error", err)
	} else if releaseAPI != nil {
		releaseAPI.Mount(mux)
		log.Info("release routes mounted")
	}

	if crashAPI, err := buildCrashReportAPI(log); err != nil {
		log.Error("crash report routes not mounted", "error", err)
	} else if crashAPI != nil {
		crashAPI.Mount(mux)
		log.Info("crash report routes mounted")
	}

	if supportAPI, err := buildSupportAPI(log); err != nil {
		log.Error("support routes not mounted", "error", err)
	} else if supportAPI != nil {
		supportAPI.Mount(mux)
		log.Info("support access routes mounted")
	}

	if syncAPI, err := buildSyncAPI(log); err != nil {
		log.Error("sync push route not mounted", "error", err)
	} else if syncAPI != nil {
		syncAPI.Mount(mux)
		log.Info("sync push route mounted")
	}

	setupAPI, err := buildSetupReadinessAPI(log)
	if err != nil {
		log.Error("setup readiness routes not mounted", "error", err)
	} else if setupAPI != nil {
		setupAPI.Mount(mux)
		log.Info("setup readiness routes mounted")
	}
	var setupService *setupstudio.Service
	if setupAPI != nil {
		setupService = setupAPI.Service
	}

	if blockAPI, err := buildReceiptBlockAPI(log, setupService); err != nil {
		log.Error("receipt block route not mounted", "error", err)
	} else if blockAPI != nil {
		blockAPI.Mount(mux)
		log.Info("receipt block route mounted")
	}

	if feesAPI, err := buildFeesAPI(log, setupService); err != nil {
		log.Error("fee routes not mounted", "error", err)
	} else if feesAPI != nil {
		feesAPI.Mount(mux)
		log.Info("fee routes mounted")
	}

	if cashAPI, err := buildCashAPI(log); err != nil {
		log.Error("cash day routes not mounted", "error", err)
	} else if cashAPI != nil {
		cashAPI.Mount(mux)
		log.Info("cash day routes mounted")
	}

	if defaulterAPI, err := buildDefaulterAPI(log); err != nil {
		log.Error("defaulter routes not mounted", "error", err)
	} else if defaulterAPI != nil {
		defaulterAPI.Mount(mux)
		log.Info("defaulter routes mounted")
	}

	if desktopAPI, err := buildDesktopWorkspaceAPI(log); err != nil {
		log.Error("desktop workspace route not mounted", "error", err)
	} else if desktopAPI != nil {
		desktopAPI.Mount(mux)
		log.Info("desktop workspace route mounted")
	}

	if brandAPI, err := buildBrandAPI(log); err != nil {
		log.Error("brand routes not mounted", "error", err)
	} else if brandAPI != nil {
		brandAPI.Mount(mux)
		log.Info("brand routes mounted")
	}

	if admissionsAPI, err := buildAdmissionsAPI(log); err != nil {
		log.Error("admissions routes not mounted", "error", err)
	} else if admissionsAPI != nil {
		admissionsAPI.Mount(mux)
		log.Info("admissions routes mounted")
	}

	if studentsAPI, err := buildStudentsAPI(log, setupService); err != nil {
		log.Error("student routes not mounted", "error", err)
	} else if studentsAPI != nil {
		studentsAPI.Mount(mux)
		log.Info("student routes mounted")
	}

	if gateAPI, err := buildGateAPI(log); err != nil {
		log.Error("gate routes not mounted", "error", err)
	} else if gateAPI != nil {
		gateAPI.Mount(mux)
		log.Info("gate routes mounted")
	}

	if importsAPI, err := buildImportsAPI(log); err != nil {
		log.Error("student import routes not mounted", "error", err)
	} else if importsAPI != nil {
		importsAPI.Mount(mux)
		log.Info("student import routes mounted")
	}

	if attendanceAPI, err := buildAttendanceAPI(log); err != nil {
		log.Error("attendance routes not mounted", "error", err)
	} else if attendanceAPI != nil {
		attendanceAPI.Mount(mux)
		log.Info("attendance routes mounted")
	}

	if teacherAPI, err := buildTeacherAPI(log); err != nil {
		log.Error("teacher routes not mounted", "error", err)
	} else if teacherAPI != nil {
		teacherAPI.Mount(mux)
		log.Info("teacher routes mounted")
	}

	if academicsAPI, err := buildAcademicsAPI(log); err != nil {
		log.Error("academics routes not mounted", "error", err)
	} else if academicsAPI != nil {
		academicsAPI.Mount(mux)
		log.Info("academics routes mounted")
	}

	if parentAPI, err := buildParentAPI(log); err != nil {
		log.Error("parent routes not mounted", "error", err)
	} else if parentAPI != nil {
		parentAPI.Mount(mux)
		log.Info("parent routes mounted")
	}

	var notifyService *notify.Service
	if notifyAPI, err := buildNotifyAPI(log); err != nil {
		log.Error("notice routes not mounted", "error", err)
	} else if notifyAPI != nil {
		notifyService = notifyAPI.Service
		notifyAPI.Mount(mux)
		log.Info("notice routes mounted")
	}

	if api, err := buildTimetableAPI(log, notifyService); err != nil {
		log.Error("timetable routes not mounted", "error", err)
	} else if api != nil {
		timetableAPI = api
		api.Mount(mux)
		log.Info("timetable routes mounted")
	}

	if examAPI, err := buildExamAPI(log); err != nil {
		log.Error("exam routes not mounted", "error", err)
	} else if examAPI != nil {
		examAPI.Mount(mux)
		log.Info("exam routes mounted")
	}

	var quranAPI *quran.Server
	if api, err := buildQuranAPI(log); err != nil {
		log.Error("quran routes not mounted", "error", err)
	} else if api != nil {
		quranAPI = api
		api.Mount(mux)
		log.Info("quran routes mounted")
	}

	if staffAPI, err := buildStaffAPI(log); err != nil {
		log.Error("staff routes not mounted", "error", err)
	} else if staffAPI != nil {
		staffAPI.Mount(mux)
		log.Info("staff routes mounted")
	}

	if workloadAPI, err := buildWorkloadAPI(log); err != nil {
		log.Error("workload routes not mounted", "error", err)
	} else if workloadAPI != nil {
		workloadAPI.Mount(mux)
		log.Info("workload routes mounted")
	}

	if payrollAPI, err := buildPayrollAPI(log); err != nil {
		log.Error("payroll routes not mounted", "error", err)
	} else if payrollAPI != nil {
		payrollAPI.Mount(mux)
		log.Info("payroll routes mounted")
	}

	if transportAPI, err := buildTransportAPI(log); err != nil {
		log.Error("transport routes not mounted", "error", err)
	} else if transportAPI != nil {
		transportAPI.Mount(mux)
		log.Info("transport routes mounted")
	}

	if storesAPI, err := buildStoresAPI(log); err != nil {
		log.Error("stores routes not mounted", "error", err)
	} else if storesAPI != nil {
		storesAPI.Mount(mux)
		log.Info("stores routes mounted")
	}

	if libraryAPI, err := buildLibraryAPI(log); err != nil {
		log.Error("library routes not mounted", "error", err)
	} else if libraryAPI != nil {
		libraryAPI.Mount(mux)
		log.Info("library routes mounted")
	}

	if safetyAPI, err := buildSafetyAPI(log); err != nil {
		log.Error("safety routes not mounted", "error", err)
	} else if safetyAPI != nil {
		safetyAPI.Mount(mux)
		log.Info("safety routes mounted")
	}

	if consentAPI, err := buildConsentAPI(log); err != nil {
		log.Error("consent routes not mounted", "error", err)
	} else if consentAPI != nil {
		consentAPI.Mount(mux)
		log.Info("consent routes mounted")
	}

	if principalAPI, err := buildPrincipalAPI(log); err != nil {
		log.Error("principal routes not mounted", "error", err)
	} else if principalAPI != nil {
		principalAPI.Mount(mux)
		log.Info("principal routes mounted")
	}

	if api, err := buildPublicAPI(log); err != nil {
		log.Error("public routes not mounted", "error", err)
	} else if api != nil {
		publicAPI = api
		api.Mount(mux)
		log.Info("public routes mounted")
	}

	if aiAPI, err := buildAIAPI(log); err != nil {
		log.Error("ai routes not mounted", "error", err)
	} else if aiAPI != nil {
		aiAPI.Mount(mux)
		log.Info("ai routes mounted")
		if copilotAPI, cerr := buildCopilotAPI(log, aigateway.AIGovernance{Service: aiAPI.Service}); cerr != nil {
			log.Error("copilot routes not mounted", "error", cerr)
		} else if copilotAPI != nil {
			copilotAPI.Mount(mux)
			log.Info("copilot routes mounted")
		}
	}

	if ownerDrawAPI, err := buildOwnerDrawAPI(log); err != nil {
		log.Error("private vault and owner draw routes not mounted", "error", err)
	} else if ownerDrawAPI != nil {
		ownerDrawAPI.Mount(mux)
		log.Info("private vault and owner draw routes mounted")
	}

	if api, err := buildLifecycleAPI(log); err != nil {
		log.Error("lifecycle routes not mounted", "error", err)
	} else if api != nil {
		lifecycleAPI = api
		api.Mount(mux)
		log.Info("lifecycle routes mounted")
	}

	if api, err := buildMultiBranchAPI(log); err != nil {
		log.Error("multi-branch routes not mounted", "error", err)
	} else if api != nil {
		api.Mount(mux)
		log.Info("multi-branch routes mounted")
	}

	if api, err := buildHostelAPI(log); err != nil {
		log.Error("hostel routes not mounted", "error", err)
	} else if api != nil {
		api.Mount(mux)
		log.Info("hostel routes mounted")
	}

	if api, err := buildGoLiveAPI(log, setupService); err != nil {
		log.Error("go-live routes not mounted", "error", err)
	} else if api != nil {
		api.Mount(mux)
		log.Info("go-live routes mounted")
	}

	if api, err := buildOfflinePlatformAPI(log); err != nil {
		log.Error("offline platform routes not mounted", "error", err)
	} else if api != nil {
		api.Mount(mux)
		log.Info("offline platform routes mounted")
	}

	if ledgerAPI, err := buildLedgerAPI(log); err != nil {
		log.Error("ledger routes not mounted", "error", err)
	} else if ledgerAPI != nil {
		ledgerAPI.Mount(mux)
		log.Info("ledger routes mounted")
	}

	if devAPI, err := buildDeviceAPI(log, entSvc, trialSvc); err != nil {
		log.Error("device routes not mounted", "error", err)
	} else if devAPI != nil {
		devAPI.Mount(mux)
		log.Info("device routes mounted")
	}

	if costAPI, err := buildCostAPI(log); err != nil {
		log.Error("cost routes not mounted", "error", err)
	} else if costAPI != nil {
		costAPI.Mount(mux)
		log.Info("cost routes mounted")
	}

	if api, err := buildConsoleAPI(log); err != nil {
		log.Error("console routes not mounted", "error", err)
	} else if api != nil {
		mux.Handle("/v1/", api)
		log.Info("console routes mounted")
	} else {
		log.Warn("console routes disabled; set CAMPUSCORE_DATABASE_URL and CAMPUSCORE_INVITE_ACCEPT_URL")
	}

	addr := strings.TrimSpace(os.Getenv("CAMPUSCORE_HTTP_ADDR"))
	if addr == "" {
		addr = defaultAddr
	}

	handler := httpx.Chain(mux, log, auth, maxBodyBytes)
	if timetableAPI != nil || quranAPI != nil || publicAPI != nil || lifecycleAPI != nil {
		// Phone calendar subscriptions use an unguessable capability URL, the
		// Quran parent summary uses an opaque parent session token, and the public
		// website is anonymous by design. None of these routes uses a staff bearer
		// token, and the public mux exposes only the website routes.
		root := http.NewServeMux()
		if publicAPI != nil {
			siteMux := http.NewServeMux()
			publicAPI.MountPublic(siteMux)
			root.Handle("/v1/website/", httpx.Chain(siteMux, log, nil, maxBodyBytes))
		}
		if lifecycleAPI != nil {
			verifyMux := http.NewServeMux()
			lifecycleAPI.MountVerify(verifyMux)
			root.Handle("/v1/lifecycle/verify/", httpx.Chain(verifyMux, log, nil, maxBodyBytes))
		}
		if timetableAPI != nil {
			publicMux := http.NewServeMux()
			timetableAPI.MountPublic(publicMux)
			root.Handle("/v1/timetable/calendar/ics", httpx.Chain(publicMux, log, nil, maxBodyBytes))
		}
		if quranAPI != nil {
			parentMux := http.NewServeMux()
			quranAPI.MountParent(parentMux)
			root.Handle("/v1/quran/parent/", httpx.Chain(parentMux, log, nil, maxBodyBytes))
		}
		root.Handle("/", handler)
		handler = root
	}
	return serve.Run(addr, handler, log)
}

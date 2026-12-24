package lease

import (
	"crypto/ed25519"
	"crypto/rand"
	"strings"
	"testing"
	"time"
)

var t0 = time.Date(2026, 12, 1, 9, 0, 0, 0, time.UTC)

var me = Expect{Tenant: "t1", Device: "pc1", MinRevocationEpoch: 3}

func genKey(t *testing.T) (ed25519.PublicKey, ed25519.PrivateKey) {
	t.Helper()
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	return pub, priv
}

func ring(t *testing.T, pub ed25519.PublicKey) *Keyring {
	t.Helper()
	kr := NewKeyring()
	if err := kr.Add("k1", pub, KeyActive, time.Time{}); err != nil {
		t.Fatal(err)
	}
	return kr
}

func base() Lease {
	return Lease{Tenant: "t1", Device: "pc1", Branches: []string{"b1"}, IssuedAt: t0, ServerTime: t0,
		ExpiresAt: t0.AddDate(0, 0, 30), MaxOfflineHours: 24 * 20, EntitlementVersion: 7, RevocationEpoch: 3,
		PolicyHash: "abc", GraceDays: 3, Kid: "k1",
		Limits: Limits{Students: 150, Branches: 1, Desktops: 2, Mobiles: 3, Watermark: true}}
}

func sign(t *testing.T, priv ed25519.PrivateKey, mod func(*Lease)) string {
	t.Helper()
	l := base()
	if mod != nil {
		mod(&l)
	}
	s, err := Sign(l, priv)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func trialEnd(days int) func(*Lease) {
	return func(l *Lease) { te := t0.AddDate(0, 0, days); l.TrialEnd = &te }
}

func TestCheckTable(t *testing.T) {
	pub, priv := genKey(t)
	kr := ring(t, pub)
	day := func(n int) time.Time { return t0.AddDate(0, 0, n) }
	cases := []struct {
		name     string
		mod      func(*Lease)
		want     Expect
		now      time.Time
		lastSeen time.Time
		mode     Mode
		reason   string
	}{
		{"paid ok", nil, me, day(1), day(1), ReadWrite, ReasonOK},
		{"tenant mismatch", nil, Expect{"other", "pc1", 3}, day(1), day(1), Locked, ReasonTenant},
		{"device mismatch", nil, Expect{"t1", "pc2", 3}, day(1), day(1), Locked, ReasonDevice},
		{"epoch behind", nil, Expect{"t1", "pc1", 4}, day(1), day(1), Locked, ReasonRevoked},
		{"epoch equal ok", nil, Expect{"t1", "pc1", 3}, day(1), day(1), ReadWrite, ReasonOK},
		{"epoch ahead ok", func(l *Lease) { l.RevocationEpoch = 9 }, me, day(1), day(1), ReadWrite, ReasonOK},
		{"expired", nil, me, day(31), day(31), Locked, ReasonExpired},
		{"max offline age", func(l *Lease) { l.MaxOfflineHours = 48 }, me, day(3), day(3), Locked, ReasonOfflineAge},
		{"within offline age", func(l *Lease) { l.MaxOfflineHours = 48 }, me, day(1), day(1), ReadWrite, ReasonOK},
		{"rollback beyond tolerance", nil, me, day(2), day(15), ReadOnly, ReasonClock},
		{"rollback within tolerance", nil, me, day(15).Add(-4 * time.Minute), day(15), ReadWrite, ReasonOK},
		{"rollback before issue", nil, me, t0.Add(-time.Hour), t0.Add(-time.Hour), ReadOnly, ReasonClock},
		{"rollback cannot revive expired", nil, me, day(2), day(40), Locked, ReasonExpired},
		{"trial day 13", trialEnd(14), me, day(13), day(13), ReadWrite, ReasonOK},
		{"trial day 14 grace", trialEnd(14), me, day(14), day(14), ReadOnly, ReasonTrialGrace},
		{"trial day 16 grace", trialEnd(14), me, day(16), day(16), ReadOnly, ReasonTrialGrace},
		{"trial day 17 locked", trialEnd(14), me, day(17), day(17), Locked, ReasonTrialEnded},
		{"trial zero grace", func(l *Lease) { trialEnd(14)(l); l.GraceDays = 0 }, me, day(14), day(14), Locked, ReasonTrialEnded},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			d, err := Check(sign(t, priv, c.mod), kr, c.want, c.now, c.lastSeen)
			if err != nil {
				t.Fatalf("unexpected error %v", err)
			}
			if d.Mode != c.mode || d.Reason != c.reason {
				t.Fatalf("got %s/%q want %s/%q", d.Mode, d.Reason, c.mode, c.reason)
			}
		})
	}
}

func TestInvalidTokensLock(t *testing.T) {
	pub, priv := genKey(t)
	kr := ring(t, pub)
	good := sign(t, priv, nil)
	parts := strings.Split(good, ".")
	otherPayload := strings.Split(sign(t, priv, func(l *Lease) { l.Limits.Students = 99999 }), ".")[1]
	_, otherPriv := genKey(t)
	cases := []struct {
		name  string
		token string
		err   error
	}{
		{"tampered signature", good[:len(good)-3] + "AAA", ErrSignature},
		{"tampered payload", parts[0] + "." + otherPayload + "." + parts[2], ErrSignature},
		{"wrong key", sign(t, otherPriv, nil), ErrSignature},
		{"old prefix", "CL1." + parts[1] + "." + parts[2], ErrFormat},
		{"two parts", parts[0] + "." + parts[1], ErrFormat},
		{"garbage", "x", ErrFormat},
		{"empty", "", ErrFormat},
		{"bad base64 sig", parts[0] + "." + parts[1] + ".!!", ErrFormat},
		{"oversize", strings.Repeat("a", maxTokenLen+1), ErrFormat},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			d, err := Check(c.token, kr, me, t0, t0)
			if err != c.err || d.Mode != Locked {
				t.Fatalf("got %v/%v want locked/%v", d.Mode, err, c.err)
			}
		})
	}
}

func TestKeyRotation(t *testing.T) {
	oldPub, oldPriv := genKey(t)
	newPub, newPriv := genKey(t)
	kr := NewKeyring()
	retireAt := t0.AddDate(0, 0, 10)
	if err := kr.Add("k1", oldPub, KeyRetiring, retireAt); err != nil {
		t.Fatal(err)
	}
	if err := kr.Add("k2", newPub, KeyActive, time.Time{}); err != nil {
		t.Fatal(err)
	}
	oldTok := sign(t, oldPriv, nil)
	newTok := sign(t, newPriv, func(l *Lease) { l.Kid = "k2" })
	if d, err := Check(oldTok, kr, me, t0.AddDate(0, 0, 5), t0); err != nil || d.Mode != ReadWrite {
		t.Fatalf("retiring key must still verify before notAfter: %v %v", d.Mode, err)
	}
	if d, err := Check(newTok, kr, me, t0.AddDate(0, 0, 5), t0); err != nil || d.Mode != ReadWrite {
		t.Fatalf("active key must verify: %v %v", d.Mode, err)
	}
	d, err := Check(oldTok, kr, me, retireAt, retireAt)
	if err != ErrKeyExpired || d.Mode != Locked || d.Reason != ReasonKeyExpired {
		t.Fatalf("expired kid must lock: %v %v %v", d.Mode, d.Reason, err)
	}
	unknown := sign(t, oldPriv, func(l *Lease) { l.Kid = "k9" })
	if d, err := Check(unknown, kr, me, t0, t0); err != ErrUnknownKid || d.Mode != Locked {
		t.Fatalf("unknown kid must lock: %v %v", d.Mode, err)
	}
	// A token signed by the old key but claiming the new kid must not verify.
	forged := sign(t, oldPriv, func(l *Lease) { l.Kid = "k2" })
	if _, err := Check(forged, kr, me, t0, t0); err != ErrSignature {
		t.Fatalf("kid swap must fail signature, got %v", err)
	}
	var nilRing *Keyring
	if _, err := Check(newTok, nilRing, me, t0, t0); err != ErrUnknownKid {
		t.Fatalf("nil keyring must reject, got %v", err)
	}
}

func TestKeyringAddValidation(t *testing.T) {
	pub, _ := genKey(t)
	kr := NewKeyring()
	if kr.Add("", pub, KeyActive, time.Time{}) == nil || kr.Add("k", pub[:5], KeyActive, time.Time{}) == nil ||
		kr.Add("k", pub, "weird", time.Time{}) == nil {
		t.Fatal("invalid keys must be rejected")
	}
	if kr.Add("k", pub, KeyActive, time.Time{}) != nil || kr.Add("k", pub, KeyActive, time.Time{}) == nil {
		t.Fatal("duplicate kid must be rejected")
	}
}

func TestSignRejectsInvalidLease(t *testing.T) {
	_, priv := genKey(t)
	mods := map[string]func(*Lease){
		"no tenant":     func(l *Lease) { l.Tenant = "" },
		"no device":     func(l *Lease) { l.Device = "" },
		"no offline":    func(l *Lease) { l.MaxOfflineHours = 0 },
		"exp<=server":   func(l *Lease) { l.ExpiresAt = l.ServerTime },
		"grace too big": func(l *Lease) { l.GraceDays = 8 },
		"neg epoch":     func(l *Lease) { l.RevocationEpoch = -1 },
	}
	for n, m := range mods {
		l := base()
		m(&l)
		if _, err := Sign(l, priv); err == nil {
			t.Errorf("%s: want error", n)
		}
	}
}

func TestPaidLeaseOmitsTrialEnd(t *testing.T) {
	_, priv := genKey(t)
	tok := sign(t, priv, nil)
	raw, err := b64.DecodeString(strings.Split(tok, ".")[1])
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), `"te"`) {
		t.Fatalf("paid lease must not carry trial end: %s", raw)
	}
}

func TestBranchScope(t *testing.T) {
	l := base()
	if !l.AllowsBranch("b1") || l.AllowsBranch("b2") {
		t.Fatal("branch scope wrong")
	}
	l.Branches = nil
	if l.AllowsBranch("b1") {
		t.Fatal("empty scope allows nothing")
	}
}

func TestDecisionCarriesLeaseFields(t *testing.T) {
	pub, priv := genKey(t)
	d, err := Check(sign(t, priv, nil), ring(t, pub), me, t0, t0)
	if err != nil || d.Lease.EntitlementVersion != 7 || d.Lease.PolicyHash != "abc" {
		t.Fatalf("decision lease: %+v %v", d.Lease, err)
	}
}

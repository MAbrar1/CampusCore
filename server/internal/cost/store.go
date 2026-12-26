package cost

import (
	"context"
	"fmt"
	"sort"
	"sync"
	"time"
)

// Store persists the platform cost center. Every method is tenant scoped where
// the record is tenant scoped; branch scope is optional for tenant-wide views.
type Store interface {
	Targets(ctx context.Context) ([]TenantTarget, error)
	ResolveScope(ctx context.Context, tenantID, branchID string) error

	InsertMeterEvent(ctx context.Context, ev MeterEvent) (MeterEvent, bool, error)
	ListMeterEvents(ctx context.Context, tenantID, month string) ([]MeterEvent, error)

	InsertSharedPool(ctx context.Context, pool SharedPool) (SharedPool, bool, error)
	ListSharedPools(ctx context.Context, tenantID, month string) ([]SharedPool, error)

	SaveBudget(ctx context.Context, in Budget, expectedVersion int64) (Budget, bool, error)
	ListBudgets(ctx context.Context, tenantID, branchID string) ([]Budget, error)

	InsertAlerts(ctx context.Context, alerts []Alert) error
	ListAlerts(ctx context.Context, budgetIDs []string, month string) ([]Alert, error)

	SaveActiveStudents(ctx context.Context, count ActiveStudentCount) (ActiveStudentCount, error)
	ListActiveStudents(ctx context.Context, tenantID, month string) ([]ActiveStudentCount, error)
}

// MemoryStore is the deterministic in-memory Store used by unit tests and
// local development. Production uses PostgresStore.
type MemoryStore struct {
	mu       sync.Mutex
	targets  []TenantTarget
	events   []MeterEvent
	pools    []SharedPool
	budgets  []Budget
	alerts   []Alert
	students []ActiveStudentCount
	seq      int64
}

func NewMemoryStore(targets []TenantTarget) *MemoryStore {
	return &MemoryStore{targets: targets}
}

func (m *MemoryStore) nextID(prefix string) string {
	m.seq++
	return fmt.Sprintf("%s-%d", prefix, m.seq)
}

func (m *MemoryStore) Targets(_ context.Context) ([]TenantTarget, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]TenantTarget, len(m.targets))
	for i, t := range m.targets {
		branches := append([]BranchTarget(nil), t.Branches...)
		out[i] = TenantTarget{ID: t.ID, Code: t.Code, Branches: branches}
	}
	return out, nil
}

func (m *MemoryStore) ResolveScope(_ context.Context, tenantID, branchID string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, t := range m.targets {
		if t.ID != tenantID {
			continue
		}
		if branchID == "" {
			return nil
		}
		for _, b := range t.Branches {
			if b.ID == branchID {
				return nil
			}
		}
		return ErrNotFound
	}
	return ErrNotFound
}

func (m *MemoryStore) InsertMeterEvent(_ context.Context, ev MeterEvent) (MeterEvent, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, existing := range m.events {
		if existing.TenantID == ev.TenantID && existing.IdempotencyKey == ev.IdempotencyKey {
			return existing, true, nil
		}
	}
	if ev.ID == "" {
		ev.ID = m.nextID("event")
	}
	if ev.CreatedAt.IsZero() {
		ev.CreatedAt = time.Now().UTC()
	}
	m.events = append(m.events, ev)
	return ev, false, nil
}

func (m *MemoryStore) ListMeterEvents(_ context.Context, tenantID, month string) ([]MeterEvent, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]MeterEvent, 0)
	for _, ev := range m.events {
		if ev.TenantID == tenantID && ev.Month == month {
			out = append(out, ev)
		}
	}
	return out, nil
}

func (m *MemoryStore) InsertSharedPool(_ context.Context, pool SharedPool) (SharedPool, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, existing := range m.pools {
		if existing.TenantID == pool.TenantID && existing.IdempotencyKey == pool.IdempotencyKey {
			return existing, true, nil
		}
	}
	if pool.ID == "" {
		pool.ID = m.nextID("pool")
	}
	if pool.CreatedAt.IsZero() {
		pool.CreatedAt = time.Now().UTC()
	}
	m.pools = append(m.pools, pool)
	return pool, false, nil
}

func (m *MemoryStore) ListSharedPools(_ context.Context, tenantID, month string) ([]SharedPool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]SharedPool, 0)
	for _, pool := range m.pools {
		if pool.TenantID == tenantID && pool.Month == month {
			out = append(out, pool)
		}
	}
	return out, nil
}

func (m *MemoryStore) SaveBudget(_ context.Context, in Budget, expectedVersion int64) (Budget, bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := range m.budgets {
		existing := &m.budgets[i]
		if existing.TenantID != in.TenantID || existing.BranchID != in.BranchID {
			continue
		}
		if existing.LastOperationID == in.LastOperationID {
			return *existing, true, nil
		}
		if expectedVersion != existing.Version {
			return Budget{}, false, ErrConflict
		}
		in.ID = existing.ID
		in.Version = existing.Version + 1
		in.UpdatedAt = time.Now().UTC()
		m.budgets[i] = in
		return in, false, nil
	}
	if expectedVersion != 0 {
		return Budget{}, false, ErrConflict
	}
	in.ID = m.nextID("budget")
	in.Version = 1
	in.UpdatedAt = time.Now().UTC()
	m.budgets = append(m.budgets, in)
	return in, false, nil
}

func (m *MemoryStore) ListBudgets(_ context.Context, tenantID, branchID string) ([]Budget, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]Budget, 0)
	for _, b := range m.budgets {
		if b.TenantID != tenantID {
			continue
		}
		if branchID != "" && b.BranchID != "" && b.BranchID != branchID {
			continue
		}
		out = append(out, b)
	}
	sort.SliceStable(out, func(i, j int) bool {
		if out[i].BranchID != out[j].BranchID {
			return out[i].BranchID < out[j].BranchID
		}
		return out[i].ID < out[j].ID
	})
	return out, nil
}

func (m *MemoryStore) InsertAlerts(_ context.Context, alerts []Alert) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	for _, a := range alerts {
		exists := false
		for _, existing := range m.alerts {
			if existing.BudgetID == a.BudgetID && existing.Month == a.Month && existing.Level == a.Level {
				exists = true
				break
			}
		}
		if exists {
			continue
		}
		if a.ID == "" {
			a.ID = m.nextID("alert")
		}
		if a.CreatedAt.IsZero() {
			a.CreatedAt = time.Now().UTC()
		}
		m.alerts = append(m.alerts, a)
	}
	return nil
}

func (m *MemoryStore) ListAlerts(_ context.Context, budgetIDs []string, month string) ([]Alert, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	want := map[string]bool{}
	for _, id := range budgetIDs {
		want[id] = true
	}
	out := make([]Alert, 0)
	for _, a := range m.alerts {
		if a.Month == month && want[a.BudgetID] {
			out = append(out, a)
		}
	}
	return out, nil
}

func (m *MemoryStore) SaveActiveStudents(_ context.Context, count ActiveStudentCount) (ActiveStudentCount, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	for i := range m.students {
		existing := &m.students[i]
		if existing.TenantID != count.TenantID || existing.BranchID != count.BranchID || existing.Month != count.Month {
			continue
		}
		count.ID = existing.ID
		count.UpdatedAt = time.Now().UTC()
		m.students[i] = count
		return count, nil
	}
	count.ID = m.nextID("students")
	count.UpdatedAt = time.Now().UTC()
	m.students = append(m.students, count)
	return count, nil
}

func (m *MemoryStore) ListActiveStudents(_ context.Context, tenantID, month string) ([]ActiveStudentCount, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := make([]ActiveStudentCount, 0)
	for _, c := range m.students {
		if c.TenantID == tenantID && c.Month == month {
			out = append(out, c)
		}
	}
	return out, nil
}

package audit

import (
	"testing"
	"time"
)

func build(t *testing.T, n int) []Event {
	t.Helper()
	var chain []Event
	var prev *Event
	for i := 0; i < n; i++ {
		e, err := Append(prev, Event{Actor: "sa-1", Action: "trial.extend", TargetType: "trial", TargetID: "t1",
			Reason: "demo", RequestID: "r", At: time.Date(2026, 12, 1, 9, i, 0, 0, time.UTC)})
		if err != nil {
			t.Fatal(err)
		}
		chain = append(chain, e)
		prev = &chain[len(chain)-1]
	}
	return chain
}

func TestIntactChain(t *testing.T) {
	if got := Verify(build(t, 5)); got != -1 {
		t.Fatalf("intact chain flagged at %d", got)
	}
}

func TestTamperDetected(t *testing.T) {
	c := build(t, 5)
	c[2].Reason = "changed"
	if got := Verify(c); got != 2 {
		t.Fatalf("want 2 got %d", got)
	}
}

func TestDeleteReorderInsert(t *testing.T) {
	c := build(t, 5)
	del := append(append([]Event{}, c[:2]...), c[3:]...)
	if Verify(del) != 2 {
		t.Fatal("deletion not detected")
	}
	re := append([]Event{}, c...)
	re[1], re[2] = re[2], re[1]
	if Verify(re) != 1 {
		t.Fatal("reorder not detected")
	}
	ins := append(append(append([]Event{}, c[:2]...), c[1]), c[2:]...)
	if Verify(ins) == -1 {
		t.Fatal("insert not detected")
	}
}

func TestRequiredFields(t *testing.T) {
	if _, err := Append(nil, Event{}); err != ErrEmptyField {
		t.Fatal("want ErrEmptyField")
	}
}

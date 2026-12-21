package clock

import (
	"testing"
	"time"
)

func TestFake(t *testing.T) {
	start := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	f := NewFake(start)
	if !f.Now().Equal(start) {
		t.Fatalf("Now = %v, want %v", f.Now(), start)
	}
	f.Advance(24 * time.Hour)
	if want := start.Add(24 * time.Hour); !f.Now().Equal(want) {
		t.Fatalf("Advance 뒤 Now = %v, want %v", f.Now(), want)
	}
	f.Set(start)
	if !f.Now().Equal(start) {
		t.Fatalf("Set 뒤 Now = %v, want %v", f.Now(), start)
	}
	defer func() {
		if recover() == nil {
			t.Fatal("음수 Advance 는 panic 이어야 함")
		}
	}()
	f.Advance(-time.Second)
}

func TestRealIsUTC(t *testing.T) {
	if loc := (Real{}).Now().Location(); loc != time.UTC {
		t.Fatalf("Real.Now 위치 = %v, want UTC", loc)
	}
}

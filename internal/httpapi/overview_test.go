package httpapi

import (
	"context"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

type fakeOverviewRepository struct {
	fakeRepository
	overview     json.RawMessage
	overviewErr  error
	refundStatus json.RawMessage
	refundErr    error
	checkoutID   string
}

func (f *fakeOverviewRepository) AdminOverview(context.Context) (json.RawMessage, error) {
	return f.overview, f.overviewErr
}
func (f *fakeOverviewRepository) CheckoutRefundStatus(_ context.Context, checkoutID string) (json.RawMessage, error) {
	f.checkoutID = checkoutID
	return f.refundStatus, f.refundErr
}

func overviewRequest(h http.Handler, method, path, role string) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, path, nil)
	req.Header.Set("Authorization", "Bearer "+strings.Repeat("t", 32))
	req.Header.Set("X-ShopStops-Actor", "admin")
	req.Header.Set("X-ShopStops-Actor-Role", role)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	return w
}

func TestAdminOverviewAuthorizationAndResponse(t *testing.T) {
	f := &fakeOverviewRepository{overview: json.RawMessage(`{"kind":"admin_overview","checkouts":{},"refunds":{"pending":0,"succeeded":0,"failed":0,"canceled":0},"manualCosts":{"recordCount":0,"totalCents":"0"},"shopperTasks":{"assigned":0,"verifiedCompleted":0,"pendingReviewEarnings":0},"generatedAt":"2026-11-24T00:00:00.000000Z"}`)}
	h := New(f, strings.Repeat("t", 32), slog.New(slog.NewTextHandler(io.Discard, nil)))
	for _, tc := range []struct {
		role string
		code int
	}{{"customer", 403}, {"merchant", 403}, {"driver", 403}, {"admin", 200}} {
		w := overviewRequest(h, "GET", "/admin/overview", tc.role)
		if w.Code != tc.code {
			t.Fatalf("role %s: %d %s", tc.role, w.Code, w.Body)
		}
	}
	w := overviewRequest(h, "GET", "/admin/overview", "admin")
	if w.Code != 200 || !strings.Contains(w.Body.String(), `"kind":"admin_overview"`) {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
}

func TestCheckoutRefundStatusAuthorizationAndNotFound(t *testing.T) {
	id := "11111111-1111-4111-8111-111111111111"
	f := &fakeOverviewRepository{refundStatus: json.RawMessage(`{"kind":"checkout_refund_status","checkoutId":"` + id + `","refunds":[]}`)}
	h := New(f, strings.Repeat("t", 32), slog.New(slog.NewTextHandler(io.Discard, nil)))
	path := "/admin/checkouts/" + id + "/refund"
	for _, tc := range []struct {
		role string
		code int
	}{{"customer", 403}, {"merchant", 403}, {"driver", 403}, {"admin", 200}} {
		w := overviewRequest(h, "GET", path, tc.role)
		if w.Code != tc.code {
			t.Fatalf("role %s: %d %s", tc.role, w.Code, w.Body)
		}
	}
	f.refundErr = ErrNotFound
	w := overviewRequest(h, "GET", path, "admin")
	if w.Code != 404 {
		t.Fatalf("%d %s", w.Code, w.Body)
	}
}

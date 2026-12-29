package gateway

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/eve32as/ShopStops-/internal/httpapi"
	jose "github.com/go-jose/go-jose/v4"
)

type tenantRepository struct {
	httpapi.Repository
	calls         atomic.Int32
	customerCalls atomic.Int32
}

func (r *tenantRepository) CatalogItems(_ context.Context, _ string) ([]httpapi.CatalogItem, error) {
	r.customerCalls.Add(1)
	return []httpapi.CatalogItem{}, nil
}

func (r *tenantRepository) MerchantStoreLocations(_ context.Context, merchantID string) ([]httpapi.MerchantStoreLocation, error) {
	r.calls.Add(1)
	switch merchantID {
	case "11111111-1111-4111-8111-111111111111":
		return []httpapi.MerchantStoreLocation{{ID: "store-a", Name: "merchant-a"}}, nil
	case "22222222-2222-4222-8222-222222222222":
		return []httpapi.MerchantStoreLocation{{ID: "store-b", Name: "merchant-b"}}, nil
	default:
		return nil, httpapi.ErrNotFound
	}
}

func TestSignedIdentityGatewayToAPI(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	forgedKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	var issuer *httptest.Server
	issuer = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/.well-known/openid-configuration":
			_ = json.NewEncoder(w).Encode(map[string]any{"issuer": issuer.URL, "jwks_uri": issuer.URL + "/keys"})
		case "/keys":
			_ = json.NewEncoder(w).Encode(jose.JSONWebKeySet{Keys: []jose.JSONWebKey{{Key: &key.PublicKey, KeyID: "test-key", Algorithm: "RS256", Use: "sig"}}})
		default:
			http.NotFound(w, r)
		}
	}))
	defer issuer.Close()

	repo := &tenantRepository{}
	var backendCalls atomic.Int32
	customerIdentity := make(chan string, 1)
	token := strings.Repeat("t", 32)
	api := httpapi.New(repo, token, slog.New(slog.NewTextHandler(io.Discard, nil)))
	backend := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		backendCalls.Add(1)
		if strings.HasSuffix(r.URL.Path, "/catalog") {
			customerIdentity <- r.Header.Get("X-ShopStops-Actor") + ":" + r.Header.Get("X-ShopStops-Actor-Role")
		}
		api.ServeHTTP(w, r)
	}))
	defer backend.Close()
	config := testConfig(backend.URL)
	config.Issuer = issuer.URL
	config.TrustedClaims = true
	verifier, err := discover(context.Background(), config, true)
	if err != nil {
		t.Fatal(err)
	}
	handler := newHandler(config, verifier)

	claims := func(role, actor string) map[string]any {
		return map[string]any{
			"iss": issuer.URL, "aud": config.Audience, "sub": "synthetic-subject",
			"exp": time.Now().Add(time.Hour).Unix(), RoleClaim: role, ActorClaim: actor,
		}
	}
	merchantA := "11111111-1111-4111-8111-111111111111"
	merchantB := "22222222-2222-4222-8222-222222222222"
	request := func(h http.Handler, method, path, raw string) *httptest.ResponseRecorder {
		t.Helper()
		r := httptest.NewRequest(method, path, nil)
		r.Header.Set("Authorization", "Bearer "+raw)
		r.Header.Set("X-ShopStops-Actor", merchantB)
		r.Header.Set("X-ShopStops-Actor-Role", "admin")
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}

	for _, tc := range []struct {
		actor, want, other string
	}{{merchantA, "merchant-a", "merchant-b"}, {merchantB, "merchant-b", "merchant-a"}} {
		w := request(handler, "GET", "/v1/merchant/store-locations",
			signedTestToken(t, key, jose.RS256, claims("merchant", tc.actor)))
		if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), tc.want) || strings.Contains(w.Body.String(), tc.other) {
			t.Fatalf("verified merchant isolation failed: status=%d body=%s", w.Code, w.Body.String())
		}
	}
	if repo.calls.Load() != 2 || backendCalls.Load() != 2 {
		t.Fatal("expected exactly two authorized backend requests")
	}

	validCustomer := signedTestToken(t, key, jose.RS256, claims("customer", merchantB))
	w := request(handler, "GET", "/v1/stores/"+testID+"/catalog", validCustomer)
	if w.Code != http.StatusOK || repo.customerCalls.Load() != 1 || <-customerIdentity != "synthetic-subject:customer" {
		t.Fatal("customer request did not use the verified subject")
	}
	missingActor := claims("merchant", merchantB)
	delete(missingActor, ActorClaim)
	expiredClaims := claims("merchant", merchantB)
	expiredClaims["exp"] = time.Now().Add(-time.Hour).Unix()
	wrongAudience := claims("merchant", merchantB)
	wrongAudience["aud"] = "another-api"
	for _, tc := range []struct {
		name, method, path, raw string
		want                    int
	}{
		{"customer cannot impersonate merchant", "GET", "/v1/merchant/store-locations", validCustomer, 403},
		{"customer cannot impersonate admin", "GET", "/v1/admin/overview", validCustomer, 403},
		{"forged signature", "GET", "/v1/merchant/store-locations", signedTestToken(t, forgedKey, jose.RS256, claims("merchant", merchantB)), 401},
		{"expired token", "GET", "/v1/merchant/store-locations", signedTestToken(t, key, jose.RS256, expiredClaims), 401},
		{"wrong audience", "GET", "/v1/merchant/store-locations", signedTestToken(t, key, jose.RS256, wrongAudience), 401},
		{"backend credential is not an identity", "GET", "/v1/merchant/store-locations", token, 401},
		{"missing merchant binding", "GET", "/v1/merchant/store-locations", signedTestToken(t, key, jose.RS256, missingActor), 401},
		{"empty merchant binding", "GET", "/v1/merchant/store-locations", signedTestToken(t, key, jose.RS256, claims("merchant", "")), 401},
		{"checkout remains blocked", "POST", "/v1/checkouts", validCustomer, 403},
		{"payment remains blocked", "POST", "/v1/checkouts/" + testID + "/payment", validCustomer, 403},
		{"driver remains blocked", "GET", "/v1/driver/routes/" + testID, signedTestToken(t, key, jose.RS256, claims("driver", merchantB)), 403},
		{"dispatch remains blocked", "POST", "/v1/dispatch/bundles", signedTestToken(t, key, jose.RS256, claims("admin", merchantB)), 403},
	} {
		t.Run(tc.name, func(t *testing.T) {
			w := request(handler, tc.method, tc.path, tc.raw)
			if w.Code != tc.want {
				t.Fatalf("status=%d want=%d", w.Code, tc.want)
			}
		})
	}
	if repo.calls.Load() != 2 || repo.customerCalls.Load() != 1 || backendCalls.Load() != 3 {
		t.Fatal("denied identity or blocked route reached the backend")
	}

	untrustedConfig := config
	untrustedConfig.TrustedClaims = false
	untrustedVerifier := *verifier
	untrustedVerifier.config = untrustedConfig
	w = request(newHandler(untrustedConfig, &untrustedVerifier), "GET", "/v1/merchant/store-locations",
		signedTestToken(t, key, jose.RS256, claims("merchant", merchantA)))
	if w.Code != http.StatusForbidden || repo.calls.Load() != 2 || repo.customerCalls.Load() != 1 || backendCalls.Load() != 3 {
		t.Fatal("disabled trusted claims granted merchant access")
	}
}

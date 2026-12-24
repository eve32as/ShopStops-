package routing

import (
	"context"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestNewOSRMClientDefaultsToValidatedLocalPort(t *testing.T) {
	client := NewOSRMClient("")
	if client == nil {
		t.Fatal("NewOSRMClient() returned nil")
	}
	if got := client.baseURL; got != "http://localhost:5001" {
		t.Fatalf("NewOSRMClient() baseURL = %q; want %q", got, "http://localhost:5001")
	}
}

func TestOSRMClientRouteLegs(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.Contains(r.URL.Path, "/route/v1/driving/") {
			t.Fatalf("unexpected path: %s", r.URL.Path)
		}
		if r.URL.Query().Get("overview") != "false" {
			t.Fatalf("expected overview=false, got %q", r.URL.Query().Get("overview"))
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"code":"Ok","routes":[{"distance":1234.5,"duration":456.7}]}`)
	}))
	defer server.Close()

	client := NewOSRMClient(server.URL)
	legs, err := client.RouteLegs(context.Background(), []Coordinate{
		{Latitude: 38.91, Longitude: -76.99},
		{Latitude: 38.92, Longitude: -77.00},
	})
	if err != nil {
		t.Fatalf("RouteLegs() returned error: %v", err)
	}
	if len(legs) != 1 {
		t.Fatalf("RouteLegs() returned %d legs; want 1", len(legs))
	}
	if legs[0].Provider != "osrm" {
		t.Fatalf("RouteLegs() provider = %q; want %q", legs[0].Provider, "osrm")
	}
	if legs[0].DistanceMeters != 1234 {
		t.Fatalf("RouteLegs() distance = %d; want %d", legs[0].DistanceMeters, 1234)
	}
	if legs[0].DurationSeconds != 457 {
		t.Fatalf("RouteLegs() duration = %d; want %d", legs[0].DurationSeconds, 457)
	}
}

func TestOSRMRouteReturnsMeasurementsAndGeometry(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("overview") != "full" || r.URL.Query().Get("geometries") != "geojson" {
			t.Errorf("geometry options = %q/%q", r.URL.Query().Get("overview"), r.URL.Query().Get("geometries"))
		}
		_, _ = io.WriteString(w, `{"code":"Ok","routes":[{"distance":1234.5,"duration":321.25,"geometry":{"coordinates":[[-77,38.9],[-76.99,38.91]]}}]}`)
	}))
	defer server.Close()
	client, err := NewValidatedOSRMClient(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	route, err := client.Route(context.Background(), []Coordinate{
		{Latitude: 38.9, Longitude: -77},
		{Latitude: 38.91, Longitude: -76.99},
	})
	if err != nil {
		t.Fatal(err)
	}
	if route.DistanceMeters != 1234.5 || route.DurationSeconds != 321.25 ||
		len(route.Coordinates) != 2 || route.Coordinates[0].Longitude != -77 {
		t.Fatalf("Route() = %+v", route)
	}
}

func TestNewValidatedOSRMClientRejectsInvalidURL(t *testing.T) {
	for _, baseURL := range []string{"", "/router", "ftp://router.example", "http://router.example?key=value", "******router.example"} {
		if _, err := NewValidatedOSRMClient(baseURL); err == nil {
			t.Errorf("NewValidatedOSRMClient(%q) succeeded", baseURL)
		}
	}
}

func TestOSRMRouteRejectsInvalidMeasurementsAndGeometry(t *testing.T) {
	tests := []struct {
		name string
		body string
	}{
		{"negative distance", `{"code":"Ok","routes":[{"distance":-1,"duration":2,"geometry":{"coordinates":[[0,0],[1,1]]}}]}`},
		{"invalid geometry", `{"code":"Ok","routes":[{"distance":1,"duration":2,"geometry":{"coordinates":[[181,0],[1,1]]}}]}`},
		{"no route", `{"code":"NoRoute","routes":[]}`},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				_, _ = fmt.Fprint(w, test.body)
			}))
			defer server.Close()
			client, err := NewValidatedOSRMClient(server.URL)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := client.Route(context.Background(), []Coordinate{{}, {Latitude: 1, Longitude: 1}}); err == nil {
				t.Fatal("Route() succeeded for invalid provider response")
			}
		})
	}
}

func TestOSRMRouteRejectsInvalidCoordinatesAndTimesOut(t *testing.T) {
	client, err := NewValidatedOSRMClient("http://router.example")
	if err != nil {
		t.Fatal(err)
	}
	for _, point := range []Coordinate{
		{Latitude: 91, Longitude: 0},
		{Latitude: 0, Longitude: 181},
		{Latitude: 0, Longitude: math.NaN()},
	} {
		if _, err := client.Route(context.Background(), []Coordinate{{}, point}); err == nil {
			t.Errorf("Route() accepted invalid coordinate %+v", point)
		}
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		<-r.Context().Done()
	}))
	defer server.Close()
	client, err = NewValidatedOSRMClient(server.URL)
	if err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	_, err = client.Route(context.Background(), []Coordinate{{}, {Latitude: 1, Longitude: 1}})
	if err == nil || !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("Route() error = %v; want deadline exceeded", err)
	}
	if time.Since(start) > 500*time.Millisecond {
		t.Fatal("Route() did not honor its request deadline")
	}
}

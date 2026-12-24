package routing

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const osrmRequestTimeout = 450 * time.Millisecond

var ErrNoRoute = errors.New("OSRM returned no route")

// Coordinate is a WGS84 point with longitude, latitude order for OSRM calls.
type Coordinate struct {
	Longitude float64
	Latitude  float64
}

type Route struct {
	DistanceMeters  float64
	DurationSeconds float64
	Coordinates     []Coordinate
}

// Leg is a single road-network segment between consecutive stops.
type Leg struct {
	DistanceMeters  int
	DurationSeconds int
	Provider        string
}

// OSRMClient queries a configured OSRM routing backend.
type OSRMClient struct {
	baseURL    string
	httpClient *http.Client
	initErr    error
}

func NewOSRMClient(baseURL string) *OSRMClient {
	if strings.TrimSpace(baseURL) == "" {
		baseURL = "http://localhost:5001"
	}
	client, err := newOSRMClient(baseURL)
	if err != nil {
		return &OSRMClient{initErr: err}
	}
	return client
}

func NewValidatedOSRMClient(baseURL string) (*OSRMClient, error) {
	if strings.TrimSpace(baseURL) == "" {
		return nil, errors.New("OSRM base URL is required")
	}
	return newOSRMClient(baseURL)
}

func newOSRMClient(baseURL string) (*OSRMClient, error) {
	parsed, err := url.Parse(strings.TrimRight(baseURL, "/"))
	if err != nil || (parsed.Scheme != "http" && parsed.Scheme != "https") ||
		parsed.Host == "" || parsed.User != nil || parsed.RawQuery != "" ||
		parsed.ForceQuery || parsed.Fragment != "" {
		return nil, errors.New("OSRM base URL must be an absolute HTTP(S) URL without credentials, query, or fragment")
	}
	return &OSRMClient{
		baseURL: parsed.String(),
		httpClient: &http.Client{
			Timeout: osrmRequestTimeout,
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
	}, nil
}

func (c *OSRMClient) Route(ctx context.Context, coordinates []Coordinate) (Route, error) {
	if len(coordinates) < 2 {
		return Route{}, errors.New("OSRM route requires at least two coordinates")
	}
	payload, err := c.fetch(ctx, coordinates, true)
	if err != nil {
		return Route{}, err
	}
	result := Route{
		DistanceMeters:  payload.Distance,
		DurationSeconds: payload.Duration,
	}
	if !validMeasurement(result.DistanceMeters) || !validMeasurement(result.DurationSeconds) {
		return Route{}, errors.New("OSRM returned invalid route measurements")
	}
	if len(payload.Geometry.Coordinates) > 10_000 {
		return Route{}, errors.New("OSRM route geometry exceeds 10000 coordinates")
	}
	result.Coordinates = make([]Coordinate, 0, len(payload.Geometry.Coordinates))
	for _, point := range payload.Geometry.Coordinates {
		if len(point) != 2 || !validCoordinate(point[0], -180, 180) ||
			!validCoordinate(point[1], -90, 90) {
			return Route{}, errors.New("OSRM returned invalid route geometry")
		}
		result.Coordinates = append(result.Coordinates, Coordinate{
			Longitude: point[0], Latitude: point[1],
		})
	}
	return result, nil
}

func (c *OSRMClient) RouteLegs(ctx context.Context, points []Coordinate) ([]Leg, error) {
	if len(points) < 2 {
		return nil, errors.New("at least two coordinates are required")
	}
	legs := make([]Leg, 0, len(points)-1)
	for i := 0; i < len(points)-1; i++ {
		payload, err := c.fetch(ctx, points[i:i+2], false)
		if err != nil {
			return nil, fmt.Errorf("route from point %d to %d: %w", i, i+1, err)
		}
		if !validMeasurement(payload.Distance) || !validMeasurement(payload.Duration) {
			return nil, errors.New("OSRM returned invalid route measurements")
		}
		legs = append(legs, Leg{
			DistanceMeters:  int(payload.Distance),
			DurationSeconds: int(math.Round(payload.Duration)),
			Provider:        "osrm",
		})
	}
	return legs, nil
}

func (c *OSRMClient) fetch(
	ctx context.Context, coordinates []Coordinate, includeGeometry bool,
) (osrmRoute, error) {
	if c == nil {
		return osrmRoute{}, errors.New("OSRM client is nil")
	}
	if c.initErr != nil {
		return osrmRoute{}, c.initErr
	}
	parts := make([]string, len(coordinates))
	for i, coordinate := range coordinates {
		if !validCoordinate(coordinate.Latitude, -90, 90) ||
			!validCoordinate(coordinate.Longitude, -180, 180) {
			return osrmRoute{}, errors.New("OSRM coordinate is out of range")
		}
		parts[i] = strconv.FormatFloat(coordinate.Longitude, 'f', -1, 64) + "," +
			strconv.FormatFloat(coordinate.Latitude, 'f', -1, 64)
	}
	requestCtx, cancel := context.WithTimeout(ctx, osrmRequestTimeout)
	defer cancel()
	query := "overview=false&alternatives=false"
	if includeGeometry {
		query = "overview=full&geometries=geojson&alternatives=false"
	}
	request, err := http.NewRequestWithContext(
		requestCtx, http.MethodGet,
		c.baseURL+"/route/v1/driving/"+strings.Join(parts, ";")+"?"+query, nil,
	)
	if err != nil {
		return osrmRoute{}, fmt.Errorf("create OSRM request: %w", err)
	}
	response, err := c.httpClient.Do(request)
	if err != nil {
		return osrmRoute{}, fmt.Errorf("OSRM request failed: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return osrmRoute{}, fmt.Errorf("OSRM returned HTTP status %d", response.StatusCode)
	}
	const maxResponseBytes = 1 << 20
	body, err := io.ReadAll(io.LimitReader(response.Body, maxResponseBytes+1))
	if err != nil {
		return osrmRoute{}, fmt.Errorf("read OSRM response: %w", err)
	}
	if len(body) > maxResponseBytes {
		return osrmRoute{}, errors.New("OSRM response exceeds 1 MiB")
	}
	var result osrmRouteResponse
	if err := json.Unmarshal(body, &result); err != nil {
		return osrmRoute{}, fmt.Errorf("decode OSRM response: %w", err)
	}
	if result.Code != "Ok" || len(result.Routes) == 0 {
		return osrmRoute{}, ErrNoRoute
	}
	return result.Routes[0], nil
}

func validCoordinate(value, minimum, maximum float64) bool {
	return !math.IsNaN(value) && !math.IsInf(value, 0) &&
		value >= minimum && value <= maximum
}

func validMeasurement(value float64) bool {
	return validCoordinate(value, 0, math.MaxInt32)
}

type osrmRouteResponse struct {
	Code   string      `json:"code"`
	Routes []osrmRoute `json:"routes"`
}

type osrmRoute struct {
	Distance float64 `json:"distance"`
	Duration float64 `json:"duration"`
	Geometry struct {
		Coordinates [][]float64 `json:"coordinates"`
	} `json:"geometry"`
}

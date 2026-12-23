# Repository-root context. Resolve and review immutable base digests before release.
# Official supported Go tag; satisfies go.mod's minimum Go 1.25.0.
FROM golang:1.26.12-bookworm@sha256:d82c8c8dab5c865232fec0667bc1d1e7796800739ec1cac0c9ba88dd744adeb0 AS build
WORKDIR /src
ENV CGO_ENABLED=0 GOTOOLCHAIN=local
COPY go.mod go.sum ./
RUN go mod download && go mod verify
COPY cmd/ ./cmd/
COPY internal/ ./internal/
COPY db/migrations/ ./db/migrations/
RUN go build -mod=readonly -trimpath -ldflags="-s -w" -o /out/shopstops-migrate ./cmd/shopstops-migrate

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /out/shopstops-migrate /shopstops-migrate
COPY --from=build /src/db/migrations /db/migrations
USER 10001:10001
ENV DATABASE_URL=
ENTRYPOINT ["/shopstops-migrate"]

# Repository-root context. Resolve and review immutable base digests before release.
# Official supported Go tag; satisfies go.mod's minimum Go 1.25.0.
FROM golang:1.26.12-bookworm@sha256:d82c8c8dab5c865232fec0667bc1d1e7796800739ec1cac0c9ba88dd744adeb0 AS build
WORKDIR /src
ENV CGO_ENABLED=0 GOTOOLCHAIN=local
# AWS RDS regional root bundle, reviewed on 2026-12-23. Fail closed if AWS
# rotates the bundle; update and review the checksum before rebuilding.
RUN curl --fail --silent --show-error --proto '=https' --tlsv1.2 --max-time 30 \
			https://truststore.pki.rds.amazonaws.com/us-east-1/us-east-1-bundle.pem \
			-o /tmp/rds-us-east-1-bundle.pem \
		&& echo 'b1711d12bae51838581281e23b6cb97b1074016873b4dafc80ed14002462dd77  /tmp/rds-us-east-1-bundle.pem' | sha256sum --check --status
COPY go.mod go.sum ./
RUN go mod download && go mod verify
COPY cmd/ ./cmd/
COPY internal/ ./internal/
COPY db/migrations/ ./db/migrations/
RUN go build -mod=readonly -trimpath -ldflags="-s -w" -o /out/shopstops-migrate ./cmd/shopstops-migrate

FROM scratch
COPY --from=build /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=build /tmp/rds-us-east-1-bundle.pem /etc/shopstops/rds-us-east-1-bundle.pem
COPY --from=build /out/shopstops-migrate /shopstops-migrate
COPY --from=build /src/db/migrations /db/migrations
USER 10001:10001
ENV DATABASE_URL=
ENTRYPOINT ["/shopstops-migrate"]

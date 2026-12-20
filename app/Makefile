VERSION ?= dev
IMAGE ?= geoip-api:local
DB_URL := https://download.db-ip.com/free/dbip-country-lite-2026-12.mmdb.gz
DB_SHA := 83d74f5ddede7aa8a842e4025318f5428e06db969593a9210b92c80b17c09c1d

.PHONY: data test integration image
data:
	@if ! echo "$(DB_SHA)  country.mmdb" | sha256sum --check --status 2>/dev/null; then \
		set -eu; tmp=$$(mktemp ./country.mmdb.XXXXXX); trap 'rm -f "$$tmp" "$$tmp.gz"' EXIT; \
		curl -fsSL --retry 3 --max-time 120 "$(DB_URL)" -o "$$tmp.gz"; \
		gzip -dc "$$tmp.gz" > "$$tmp"; \
		echo "$(DB_SHA)  $$tmp" | sha256sum -c -; mv "$$tmp" country.mmdb; \
	fi

.PHONY: lint unit smoke
test: lint unit

lint:
	test -z "$$(gofmt -l .)"
	go vet -tags=integration ./...

unit:
	go test -race -count=1 -coverprofile=coverage.out ./...

smoke:
	IMAGE="$(IMAGE)" sh smoke.sh

integration: data
	sh integration.sh

image: data
	CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w -X main.version=$(VERSION)" -o geoip .
	docker build $(if $(RUNTIME),--build-arg RUNTIME=$(RUNTIME)) -t $(IMAGE) .

# Use the workstation network when the Docker daemon cannot reach gcr.io.
.PHONY: image-local
image-local:
	@set -eu; tmp=$$(mktemp); trap 'rm -f "$$tmp"' EXIT; \
	base=$$(sed -n 's/^ARG RUNTIME=//p' Dockerfile); \
	go run github.com/google/go-containerregistry/cmd/crane@v0.22.1 pull \
	  --platform linux/$$(go env GOARCH) "$$base" "$$tmp"; \
	docker load -i "$$tmp"
	$(MAKE) image RUNTIME=gcr.io/distroless/static-debian13:i-was-a-digest

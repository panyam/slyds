.PHONY: build setup-tools install test clean version examples examples-serve gh-pages \
       demo demo-smoke dev-http dev-sse dev-stdio dev-http-auth dev-sse-auth tunnel \
       cover cover-html cover-func hooks prepush tag-next

VERSION ?= $(shell git describe --tags --always --dirty 2>/dev/null || echo "dev")
LDFLAGS := -X github.com/panyam/slyds/cmd.Version=$(VERSION)
REPORT_DIR := tests/reports
CI_GROUPS := test

# Build the slyds binary
build:
	go build -ldflags="$(LDFLAGS)" -o slyds .

# Install required Go tools
setup-tools:
	go install github.com/spf13/cobra-cli@latest

# Install slyds into $GOBIN
install:
	go build -ldflags="$(LDFLAGS)" -o ${GOBIN}/slyds .

# run_stage runs a make target as a testall stage with logging and pass/fail tracking.
define run_stage
	echo "--- [$(1)/$(2)] $(3) ---" | tee -a $(REPORT_DIR)/run.log; \
	if $(MAKE) -s $(4) >> $(REPORT_DIR)/run.log 2>&1; then \
		echo "  PASS: $(3)" | tee -a $(REPORT_DIR)/run.log; PASS=$$((PASS+1)); STAGES="$$STAGES $(3):PASS"; \
	else \
		echo "  FAIL: $(3)" | tee -a $(REPORT_DIR)/run.log; FAIL=$$((FAIL+1)); STAGES="$$STAGES $(3):FAIL"; \
	fi;
endef

# Run ALL tests (unit + e2e + coverage + keycloak) with pass/fail tracking
testall:
	@mkdir -p $(REPORT_DIR)
	@echo "=== slyds Comprehensive Test Suite ===" | tee $(REPORT_DIR)/run.log
	@echo "Started: $$(date)" | tee -a $(REPORT_DIR)/run.log
	@PASS=0; FAIL=0; STAGES=""; \
	echo "" | tee -a $(REPORT_DIR)/run.log; \
	$(call run_stage,1,4,unit,test) \
	$(call run_stage,2,4,e2e,e2e) \
	$(call run_stage,3,4,coverage,cover-html) \
	$(call run_stage,4,4,keycloak,testkcl-auto) \
	echo "" | tee -a $(REPORT_DIR)/run.log; \
	echo "=== Results: $$PASS passed, $$FAIL failed ===" | tee -a $(REPORT_DIR)/run.log; \
	echo "Finished: $$(date)" | tee -a $(REPORT_DIR)/run.log; \
	echo "Full log: $(REPORT_DIR)/run.log"; \
	[ $$FAIL -eq 0 ]

# Run tests
test:
	go test ./...

# Run MCP e2e tests only (full agent workflow via httptest)
e2e:
	go test ./cmd/... -run E2E -v

# Coverage summary
cover:
	go test -cover ./... -count=1

# Coverage with HTML report
cover-html:
	@mkdir -p $(REPORT_DIR)
	go test -coverprofile=$(REPORT_DIR)/coverage.out ./... -count=1
	go tool cover -html=$(REPORT_DIR)/coverage.out -o $(REPORT_DIR)/coverage.html
	@echo "Coverage report: $(REPORT_DIR)/coverage.html"

# Per-function coverage sorted by lowest
cover-func:
	@mkdir -p $(REPORT_DIR)
	go test -coverprofile=$(REPORT_DIR)/coverage.out ./... -count=1
	go tool cover -func=$(REPORT_DIR)/coverage.out | sort -k3 -n | head -30

# CI runs these, on GitHub (one group per job in .github/workflows/test.yml) and locally
# (panyam/ci-actions local-ci). scripts/ci.sh holds the commands.
.PHONY: ci $(addprefix ci-,$(CI_GROUPS))
ci:
	@./scripts/ci.sh all

$(addprefix ci-,$(CI_GROUPS)):
	@./scripts/ci.sh $(@:ci-%=%)

# Installs local-ci's pre-push hook in this clone. It runs make prepush while CI runs on GitHub,
# and make ci when the repo's CI_MODE is local.
hooks:
	@scripts/local-ci install-hook

# What the pre-push hook runs while CI runs on GitHub: go vet, in about a second.
prepush:
	go vet ./...

# devci runs this after a green run on the default branch, in a worktree detached at that
# commit. It tags the next patch version without a GitHub release; `dagbump publish` makes the
# release later. The flags are in dagbump's README, "Staged releases".
tag-next:
	go run github.com/panyam/devloop/cmd/dagbump@v0.8.8 release --next-patch --no-github-release --allow-lagging --branch $(LOCAL_CI_BRANCH)

# Print the version that would be injected
version:
	@echo $(VERSION)

# Clean build artifacts
clean:
	rm -f slyds

resymlink:
	mkdir -p locallinks
	rm -Rf locallinks/*
	cd locallinks && ln -s ~/newstack

EXAMPLES := examples/slyds-intro examples/rich-content examples/hacker-showcase

# Build all example presentations into examples/dist/
examples: build
	@mkdir -p examples/dist/examples
	@for dir in $(EXAMPLES); do \
		./slyds build "$$dir"; \
		name=$$(basename "$$dir"); \
		mkdir -p "examples/dist/examples/$$name"; \
		cp "$$dir/dist/index.html" "examples/dist/examples/$$name/"; \
	done
	@cp examples/landing/index.html examples/dist/
	@echo "Examples built to examples/dist/"

# Serve built examples locally
examples-serve: examples
	@echo "Serving examples at http://localhost:8080"
	@cd examples/dist && python3 -m http.server 8080

# Deploy examples to gh-pages branch
gh-pages: examples
	@echo "Deploying to gh-pages branch..."
	@if [ -d examples/dist/.git ]; then \
		echo "Error: examples/dist appears to be a git repo. Please remove it first."; \
		exit 1; \
	fi
	@cd examples/dist && \
		touch .nojekyll && \
		git init && \
		git add -A && \
		git commit -m "Deploy examples to GitHub Pages" && \
		git branch -M gh-pages && \
		git remote add origin git@panyam-github:panyam/slyds.git && \
		git push -f origin gh-pages
	@echo "Deployed! Enable GitHub Pages in repo settings to serve from gh-pages branch."
	@rm -rf examples/dist/.git

# =============================================================================
# Demo decks + dev servers
# =============================================================================

DEMO_DIR := /tmp/slyds-demo
SLYDS_MCP_PORT ?= 8274

# Scaffold 3 demo decks for testing all transports and LLM integrations.
demo: build
	@rm -rf $(DEMO_DIR)
	@mkdir -p $(DEMO_DIR)
	@cd $(DEMO_DIR) && $(CURDIR)/slyds init "Getting Started" --theme default -n 3
	@cd $(DEMO_DIR) && $(CURDIR)/slyds init "Dark Mode Talk" --theme dark -n 5
	@cd $(DEMO_DIR) && $(CURDIR)/slyds init "Corporate Review" --theme corporate -n 4
	@echo ""
	@echo "Demo decks scaffolded in $(DEMO_DIR)/"
	@echo "  getting-started/   (3 slides, default theme)"
	@echo "  dark-mode-talk/    (5 slides, dark theme)"
	@echo "  corporate-review/  (4 slides, corporate theme)"

# Smoke test: exercise the Workspace layer end-to-end without starting a
# server. First checks `slyds ws info` and `slyds ws list`, then starts a
# real MCP server in the background, calls list_decks via curl/JSON-RPC,
# and tears everything down. Verifies both the CLI workspace path and the
# MCP middleware path resolve the same decks.
# Runs analyze_deck as an MCP task over the demo decks and prints each status
# update. Uses a stub analyzer; override with a real one, for example
#   make demo-tasks ANALYZE_CMD='agent -p --output-format text {prompt}'
ANALYZE_CMD ?= $(CURDIR)/scripts/analyze-stub.sh
demo-tasks: demo
	$(CURDIR)/slyds ws analyze dark-mode-talk --deck-root $(DEMO_DIR) --analyze-cmd "$(ANALYZE_CMD)"

.PHONY: demo-tasks

demo-smoke: demo
	@set -e; \
	echo "== slyds ws info =="; \
	$(CURDIR)/slyds ws info --deck-root $(DEMO_DIR); \
	echo ""; \
	echo "== slyds ws list =="; \
	$(CURDIR)/slyds ws list --deck-root $(DEMO_DIR); \
	echo ""; \
	echo "== slyds ws list --json =="; \
	$(CURDIR)/slyds ws list --deck-root $(DEMO_DIR) --json; \
	echo ""; \
	echo "== starting slyds mcp (http) =="; \
	$(CURDIR)/slyds mcp --listen 127.0.0.1:6275 --deck-root $(DEMO_DIR) > /tmp/slyds-smoke.log 2>&1 & \
	SRV_PID=$$!; \
	trap "kill $$SRV_PID 2>/dev/null; rm -f /tmp/slyds-smoke.log" EXIT; \
	sleep 1; \
	echo "== initialize session =="; \
	RESP=$$(curl -s -i -X POST http://127.0.0.1:6275/mcp \
	  -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
	  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"smoke","version":"1"}}}'); \
	SESSION=$$(printf '%s' "$$RESP" | awk -F': ' 'tolower($$1)=="mcp-session-id"{gsub(/[\r\n]/,"",$$2); print $$2}'); \
	if [ -z "$$SESSION" ]; then echo "FAIL: no session id from initialize"; echo "$$RESP"; exit 1; fi; \
	echo "session: $$SESSION"; \
	curl -s -X POST http://127.0.0.1:6275/mcp \
	  -H "Mcp-Session-Id: $$SESSION" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
	  -d '{"jsonrpc":"2.0","method":"notifications/initialized"}' > /dev/null; \
	echo "== tools/call list_decks =="; \
	CALL=$$(curl -s -X POST http://127.0.0.1:6275/mcp \
	  -H "Mcp-Session-Id: $$SESSION" -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' \
	  -d '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"list_decks","arguments":{}}}'); \
	echo "$$CALL"; \
	echo "$$CALL" | grep -q 'getting-started' || { echo "FAIL: list_decks missing getting-started"; exit 1; }; \
	echo ""; \
	echo "OK — CLI ws and MCP list_decks agree on deck set."

# Dev: Streamable HTTP on :$(SLYDS_MCP_PORT)
dev-http: demo
	@echo ""
	@echo "  MCP endpoint: http://127.0.0.1:$(SLYDS_MCP_PORT)/mcp"
	@echo "  Landing page: http://127.0.0.1:$(SLYDS_MCP_PORT)/"
	@echo ""
	./slyds mcp --listen 127.0.0.1:$(SLYDS_MCP_PORT) --deck-root $(DEMO_DIR)

# Dev: SSE on :$(SLYDS_MCP_PORT)
dev-sse: demo
	@echo ""
	@echo "  MCP endpoint: http://127.0.0.1:$(SLYDS_MCP_PORT)/sse"
	@echo "  Landing page: http://127.0.0.1:$(SLYDS_MCP_PORT)/"
	@echo ""
	./slyds mcp --sse --listen 127.0.0.1:$(SLYDS_MCP_PORT) --deck-root $(DEMO_DIR)

# Dev: stdio (for pipe testing or manual JSON-RPC)
dev-stdio: demo
	./slyds mcp --stdio --deck-root $(DEMO_DIR)

# Dev: HTTP with bearer auth
dev-http-auth: demo
	@echo ""
	@echo "  MCP endpoint: http://127.0.0.1:$(SLYDS_MCP_PORT)/mcp"
	@echo "  Landing page: http://127.0.0.1:$(SLYDS_MCP_PORT)/"
	@echo "  Token: dev-secret"
	@echo ""
	./slyds mcp --listen 127.0.0.1:$(SLYDS_MCP_PORT) --deck-root $(DEMO_DIR) --token dev-secret

# Dev: SSE with bearer auth
dev-sse-auth: demo
	@echo ""
	@echo "  MCP endpoint: http://127.0.0.1:$(SLYDS_MCP_PORT)/sse"
	@echo "  Landing page: http://127.0.0.1:$(SLYDS_MCP_PORT)/"
	@echo "  Token: dev-secret"
	@echo ""
	./slyds mcp --sse --listen 127.0.0.1:$(SLYDS_MCP_PORT) --deck-root $(DEMO_DIR) --token dev-secret

# Start a localhost tunnel (requires ngrok or cloudflared)
tunnel:
	@bash scripts/tunnel.sh

# =============================================================================
# Keycloak auth tests
# =============================================================================

KC_PORT := 8180
KC_CONTAINER := slyds-keycloak
KC_REALM := slyds-test
KC_IMAGE := quay.io/keycloak/keycloak:26.0

upkcl: ## Start Keycloak container for auth interop tests
	@if curl -sf http://localhost:$(KC_PORT)/realms/$(KC_REALM) > /dev/null 2>&1; then \
		echo "Keycloak already running on port $(KC_PORT) — skipping start"; \
	else \
		docker rm -f $(KC_CONTAINER) 2>/dev/null || true; \
		docker run -d --name $(KC_CONTAINER) \
			-p $(KC_PORT):8080 \
			-e KC_BOOTSTRAP_ADMIN_USERNAME=admin \
			-e KC_BOOTSTRAP_ADMIN_PASSWORD=admin \
			-v $(PWD)/tests/keycloak/realm.json:/opt/keycloak/data/import/realm.json \
			$(KC_IMAGE) start-dev --import-realm \
			--log-level=INFO,org.keycloak.events:DEBUG; \
		echo "Keycloak starting on port $(KC_PORT)... (realm import takes ~30s)"; \
		echo "Run 'make kcllogs' to watch startup, 'make testkcl' when ready"; \
	fi

downkcl: ## Stop Keycloak container
	docker rm -f $(KC_CONTAINER) 2>/dev/null || true

kcllogs: ## View Keycloak container logs
	docker logs -f $(KC_CONTAINER)

testkcl: ## Run Keycloak auth interop tests (requires Docker, run upkcl first)
	go test ./cmd/ -run 'TestKC_' -count=1 -timeout 120s -v

testkcl-auto: ## Start Keycloak if needed, run interop tests, stop after
	@if ! curl -sf http://localhost:$(KC_PORT)/realms/$(KC_REALM) > /dev/null 2>&1; then \
		echo "Starting Keycloak for interop tests..."; \
		$(MAKE) upkcl; \
		echo "Waiting for Keycloak realm..."; \
		for i in $$(seq 1 60); do \
			curl -sf http://localhost:$(KC_PORT)/realms/$(KC_REALM) > /dev/null 2>&1 && break; \
			sleep 2; \
		done; \
		KC_STARTED=1; \
	fi; \
	go test ./cmd/ -run 'TestKC_' -count=1 -timeout 120s -v; \
	EXIT=$$?; \
	if [ "$${KC_STARTED:-}" = "1" ]; then $(MAKE) downkcl; fi; \
	exit $$EXIT

.PHONY: upkcl downkcl kcllogs testkcl testkcl-auto testall

# =============================================================================
# Dependency management
# =============================================================================

MCPKIT_MODS := github.com/panyam/mcpkit github.com/panyam/mcpkit/ext/auth github.com/panyam/mcpkit/ext/tasks github.com/panyam/mcpkit/ext/ui

bump-mcpkit: ## Bump all mcpkit modules to the same version. Usage: make bump-mcpkit V=v0.5.1
	@if [ -z "$(V)" ]; then echo "Usage: make bump-mcpkit V=v0.5.1"; exit 1; fi
	@echo "Bumping mcpkit modules to $(V)..."
	GONOSUMDB=github.com/panyam/* GONOSUMCHECK=github.com/panyam/* GOPROXY=direct \
		go get $(foreach mod,$(MCPKIT_MODS),$(mod)@$(V))
	go mod tidy
	@echo "Done. Verify with: grep mcpkit go.mod"

.PHONY: bump-mcpkit

# =============================================================================
# Security audit
# =============================================================================

# Full security audit: dependency vulns + code patterns + secrets
audit:
	@echo "=== govulncheck ==="
	govulncheck ./...
	@echo ""
	@echo "=== gosec ==="
	gosec -quiet -severity=medium ./... || true
	@echo ""
	@echo "=== gitleaks ==="
	gitleaks detect --source . -v 2>/dev/null || echo "gitleaks not installed (go install github.com/gitleaks/gitleaks/v8@latest)"
	@echo ""
	@echo "=== Audit complete ==="

.PHONY: audit

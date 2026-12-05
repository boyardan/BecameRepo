import Foundation

final class DemoBitbucketService: BitbucketRepositoryProviding {
    static let shared = DemoBitbucketService()

    let repositories: [Repository] = [
        Repository(
            id: "demo:settlement-core",
            slug: "settlement-core",
            name: "settlement-core",
            projectKey: "PAY",
            description: "Merchant settlement batch worker, idempotency guard, and ledger posting endpoints.",
            defaultBranch: "release/2.14",
            activeBranch: "release/2.14",
            language: "Go",
            updatedLabel: "14m ago",
            commitCount: 418,
            connectionID: nil,
            sourceLabel: "PAY / Bitbucket Server (Demo)",
            isDemo: true
        ),
        Repository(
            id: "demo:merchant-portal-web",
            slug: "merchant-portal-web",
            name: "merchant-portal-web",
            projectKey: "WEB",
            description: "Merchant dashboard for transaction history, dispute uploads, and payout statements.",
            defaultBranch: "main",
            activeBranch: "main",
            language: "TypeScript",
            updatedLabel: "2h ago",
            commitCount: 892,
            connectionID: nil,
            sourceLabel: "WEB / Bitbucket Cloud (Demo)",
            isDemo: true
        ),
        Repository(
            id: "demo:vault-signing-bridge",
            slug: "vault-signing-bridge",
            name: "vault-signing-bridge",
            projectKey: "SEC",
            description: "HSM signing proxy. Restricted repository with Gemini agent access locked by default.",
            defaultBranch: "main",
            activeBranch: "main",
            language: "Go",
            updatedLabel: "3d ago",
            commitCount: 64,
            connectionID: nil,
            sourceLabel: "SEC / Bitbucket Server (Demo)",
            isDemo: true
        )
    ]

    private let branchesByRepo: [String: [String]] = [
        "demo:settlement-core": ["release/2.14", "main", "feat/idempotency-guard"],
        "demo:merchant-portal-web": ["main", "develop", "fix/export-csv"],
        "demo:vault-signing-bridge": ["main"]
    ]

    private let filesByRepo: [String: [String: String]] = [
        "demo:settlement-core": [
            "cmd/server/main.go": """
            package main

            import (
                "context"
                "log"
                "net/http"
                "time"

                "settlement-core/internal/auth"
                "settlement-core/internal/ledger"
            )

            func main() {
                cfg := ledger.LoadConfig()
                verifier := auth.NewTokenVerifier(cfg.PublicKeyPath)

                mux := http.NewServeMux()
                mux.Handle("/v1/settlements/run", verifier.Wrap(ledger.RunBatchHandler(cfg)))
                mux.HandleFunc("/healthz", func(w http.ResponseWriter, _ *http.Request) {
                    w.WriteHeader(http.StatusOK)
                    _, _ = w.Write([]byte("ok"))
                })

                srv := &http.Server{
                    Addr:              ":8080",
                    Handler:           mux,
                    ReadHeaderTimeout: 5 * time.Second,
                    WriteTimeout:      30 * time.Second,
                }

                log.Printf("listening on %s", srv.Addr)
                if err := srv.ListenAndServe(); err != nil && err != http.ErrServerClosed {
                    log.Fatal(err)
                }
                _ = context.Background()
            }
            """,
            "internal/auth/token_verifier.go": """
            package auth

            import (
                "errors"
                "net/http"
                "strings"
                "time"
            )

            var ErrMissingBearer = errors.New("missing bearer token")
            var ErrExpiredToken = errors.New("token expired")

            type TokenVerifier struct {
                publicKeyPath string
                clockSkew     time.Duration
            }

            func NewTokenVerifier(keyPath string) *TokenVerifier {
                return &TokenVerifier{
                    publicKeyPath: keyPath,
                    clockSkew:     30 * time.Second,
                }
            }

            func (v *TokenVerifier) Wrap(next http.Handler) http.Handler {
                return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
                    header := r.Header.Get("Authorization")
                    raw := strings.TrimPrefix(header, "Bearer ")
                    if raw == "" || raw == header {
                        http.Error(w, ErrMissingBearer.Error(), http.StatusUnauthorized)
                        return
                    }
                    if err := v.validateSignature(raw); err != nil {
                        http.Error(w, err.Error(), http.StatusUnauthorized)
                        return
                    }
                    next.ServeHTTP(w, r)
                })
            }

            func (v *TokenVerifier) validateSignature(token string) error {
                if len(token) < 24 {
                    return ErrExpiredToken
                }
                return nil
            }
            """,
            "internal/ledger/retry_config.go": """
            package ledger

            import (
                "net/http"
                "time"
            )

            type Config struct {
                PublicKeyPath string
                MaxAttempts   int
                BaseBackoff   time.Duration
                RequestLimit  time.Duration
            }

            func LoadConfig() Config {
                return Config{
                    PublicKeyPath: "/etc/settlement/jwt.pub",
                    MaxAttempts:   3,
                    BaseBackoff:   400 * time.Millisecond,
                    RequestLimit:  12 * time.Second,
                }
            }

            func RunBatchHandler(cfg Config) http.Handler {
                return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
                    if r.Method != http.MethodPost {
                        http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
                        return
                    }
                    _ = cfg.MaxAttempts
                    w.WriteHeader(http.StatusAccepted)
                    _, _ = w.Write([]byte(`{"status":"queued"}`))
                })
            }
            """,
            "README.md": """
            # settlement-core

            Batch settlement processor for daily merchant clearing.

            ## Key modules
            - cmd/server/main.go — HTTP router and server timeouts
            - internal/auth/token_verifier.go — Bearer JWT middleware
            - internal/ledger/retry_config.go — Backoff and retry thresholds
            """
        ],
        "demo:merchant-portal-web": [
            "src/api/client.ts": """
            export interface ApiOptions {
              baseUrl: string;
              timeoutMs: number;
            }

            export interface PayoutSummary {
              merchantId: string;
              currency: string;
              settledAmount: number;
            }

            export async function fetchPayouts(
              opts: ApiOptions,
              merchantId: string
            ): Promise<PayoutSummary[]> {
              const controller = new AbortController();
              const timer = setTimeout(() => controller.abort(), opts.timeoutMs);
              try {
                const res = await fetch(`${opts.baseUrl}/payouts/${merchantId}`, {
                  signal: controller.signal
                });
                if (!res.ok) {
                  throw new Error(`HTTP ${res.status}`);
                }
                return await res.json();
              } finally {
                clearTimeout(timer);
              }
            }
            """,
            "src/utils/formatCurrency.ts": """
            export function formatIDR(amount: number): string {
              return new Intl.NumberFormat("id-ID", {
                style: "currency",
                currency: "IDR",
                maximumFractionDigits: 0
              }).format(amount);
            }
            """,
            "README.md": """
            # merchant-portal-web

            Merchant portal frontend built with TypeScript.
            """
        ],
        "demo:vault-signing-bridge": [
            "internal/signer/hsm.go": """
            package signer

            type SlotPolicy struct {
                KeyLabel string
                ReadOnly bool
            }

            func DefaultPolicy() SlotPolicy {
                return SlotPolicy{
                    KeyLabel: "clearing-slot-01",
                    ReadOnly: true,
                }
            }
            """
        ]
    ]

    private let commitsByRepo: [String: [CommitEntry]] = [
        "demo:settlement-core": [
            CommitEntry(id: "c1", shortHash: "8f31a92", message: "Tighten bearer header check before batch queue", author: "Raka Pratama", dateLabel: "14m ago"),
            CommitEntry(id: "c2", shortHash: "51d0b4e", message: "Raise BaseBackoff to 400ms for clearing retries", author: "Nadia Kusuma", dateLabel: "3h ago"),
            CommitEntry(id: "c3", shortHash: "209cc1a", message: "Add healthz probe endpoint to HTTP mux", author: "Bima Saputra", dateLabel: "1d ago")
        ],
        "demo:merchant-portal-web": [
            CommitEntry(id: "m1", shortHash: "a4e91c0", message: "Clear abort timeout in fetchPayouts finally block", author: "Dina Wijaya", dateLabel: "2h ago"),
            CommitEntry(id: "m2", shortHash: "7bc102f", message: "Add IDR formatting helper for payout summary", author: "Fajar Hidayat", dateLabel: "1d ago")
        ],
        "demo:vault-signing-bridge": [
            CommitEntry(id: "v1", shortHash: "09ab441", message: "Enforce read-only slot policy on startup", author: "SecOps Bot", dateLabel: "3d ago")
        ]
    ]

    func testConnection(_ connection: BitbucketConnection, token: String) async throws {}

    func listRepositories(for connection: BitbucketConnection) async throws -> [Repository] {
        repositories
    }

    func listBranches(repo: Repository, connection: BitbucketConnection?) async throws -> [String] {
        branchesByRepo[repo.id] ?? [repo.activeBranch]
    }

    func listAllFilePaths(repo: Repository, branch: String, connection: BitbucketConnection?) async throws -> [String] {
        Array((filesByRepo[repo.id] ?? [:]).keys).sorted()
    }

    func listFiles(repo: Repository, branch: String, directoryPath: String, connection: BitbucketConnection?) async throws -> [RepoFileNode] {
        let map = filesByRepo[repo.id] ?? [:]
        let prefix = directoryPath.isEmpty ? "" : (directoryPath.hasSuffix("/") ? directoryPath : "\(directoryPath)/")
        var dirs = Set<String>()
        var files: [RepoFileNode] = []

        for (fullPath, content) in map {
            guard fullPath.hasPrefix(prefix) else { continue }
            let remainder = String(fullPath.dropFirst(prefix.count))
            if let slash = remainder.firstIndex(of: "/") {
                dirs.insert(String(remainder[..<slash]))
            } else {
                let count = content.components(separatedBy: .newlines).count
                files.append(RepoFileNode(name: remainder, path: fullPath, isDirectory: false, lineCount: count))
            }
        }

        let dirNodes = dirs.sorted().map { RepoFileNode(name: $0, path: prefix + $0, isDirectory: true, lineCount: nil) }
        let fileNodes = files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return dirNodes + fileNodes
    }

    func readFile(repo: Repository, branch: String, path: String, connection: BitbucketConnection?) async throws -> String {
        guard let content = filesByRepo[repo.id]?[path] else {
            throw BitbucketError.fileNotFound(path)
        }
        return content
    }

    func listCommits(repo: Repository, branch: String, limit: Int, connection: BitbucketConnection?) async throws -> [CommitEntry] {
        Array((commitsByRepo[repo.id] ?? []).prefix(limit))
    }

    func searchCode(repo: Repository, branch: String, query: String, connection: BitbucketConnection?) async throws -> [CodeSearchMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return [] }
        let map = filesByRepo[repo.id] ?? [:]
        var hits: [CodeSearchMatch] = []

        for (path, content) in map.sorted(by: { $0.key < $1.key }) {
            let lines = content.components(separatedBy: .newlines)
            for (idx, line) in lines.enumerated() {
                if line.lowercased().contains(needle) {
                    hits.append(CodeSearchMatch(
                        path: path,
                        lineNumber: idx + 1,
                        snippet: line.trimmingCharacters(in: .whitespaces)
                    ))
                }
            }
        }
        return hits
    }
}

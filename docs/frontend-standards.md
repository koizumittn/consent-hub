---
type: standard
title: フロントエンド開発標準要件定義書（React SPA）
description: consent-hub における3つのReact SPA（ArrangerForm / ConsentForm / OperateUI）の開発標準、セキュリティ要件、エージェント責務別ガイドライン、および検証・トレーサビリティ基準
version: 2.0.0
okf_version: "0.2"
tags:
  - consent-hub
  - frontend
  - react
  - spa
  - form
  - security
  - standards
sources:
  - docs/requirements.md
  - docs/architecture.md
  - docs/adr/0001-tech-stack.md
  - .agents/rules/project-context.md
  - https://docs.google.com/document/d/1-dFJhYAxeSmLy6WxOwSHJbp5C-Bdm_CxIJ9XtRBy_Cg/edit?usp=drivesdk
generated:
  by: agent:antigravity
  at: "2026-12-22T23:45:00+09:00"
---

# フロントエンド開発標準要件定義書（React SPA）

本定義書は、フロントエンド（React SPA）の開発標準、セキュリティ要件、運用・UI/UX要件、および**実装・テスト後の充足確認（トレーサビリティ）基準**を定義する**唯一のマスター仕様書（SSOT）**です。

AIエージェントの実行単位に合わせて章を構成しているため、**タスクに応じて必要な章のみを参照**してください。日常の機能実装では、本ファイルから抽出した軽量ルール [`.agents/rules/frontend-guardrails.md`](../.agents/rules/frontend-guardrails.md) を常時ロードします。

| エージェント実行単位 | 参照先 | 目的 |
| :--- | :--- | :--- |
| **1. 設計（Design / Spec）** | 本書 **第0章** + 各アプリの `requirements.md` | 対象UI判定、セキュリティ境界、Tier方針、技術スタックの整合確認 |
| **2. 基盤構築（Bootstrap）** | 本書 **第1章** | 認証基盤、APIクライアント、ESLint/Prettier、CI/CD、共通UI基盤の構築（完了後は機能実装時に参照しない） |
| **3. 機能実装（Feature）** | [`.agents/rules/frontend-guardrails.md`](../.agents/rules/frontend-guardrails.md)（必要時のみ本書 **第2章**） | 画面・フォーム・フック・Unitテスト実装時の最小ガードレール遵守 |
| **4. 検証・監査（Verify）** | 本書 **第3章** | 機械検証コマンドの実行、および全要件IDの充足確認・証跡化 |

---

# 第0章：概要・適用範囲・セキュリティ境界（設計フェーズ用）

## 0.1 プロジェクト前提と対象UIマトリクス

`consent-hub` は3つの独立した React SPA を持ち、**認証・アクセス制御方式がUIごとに異なります**。AIエージェントは対象UIの区分を確認し、不要な認証機能や過剰な防御を実装しないでください。

| 区分 | アプリ名 | 対象パス / 主用途 | 認証・アクセス制御方式 | 主な固有要件 |
| :--- | :--- | :--- | :--- | :--- |
| **`A`** | `ArrangerForm`（手配フォーム） | 担当会社別 SPA / 利用者情報入力・同意URL発行 | ログインなし（**CloudFront Functions IP 制限**） | `SEC-A*` 非対象、誤操作防止・PII非露出が必須 |
| **`B`** | `ConsentForm`（同意フォーム） | スマホ主体 SPA / 複数PDF閲覧・同意送信 | ログインなし（**256bit 同意 URL トークン**） | `SEC-B12`（URLトークン/署名付きURL）、`UI-15`（PDF閲覧検知） |
| **`C`** | `OperateUI`（管理 UI） | 運用者向け SPA / 同意状況・ドキュメント管理 | **OIDC**（Amazon Cognito → 本番 Entra ID 連携） | `SEC-A01〜A08` すべて適用 |
| **`All`** | 全UI共通 | A / B / C すべて | 各UIの前提に従う | 共通セキュリティ・フォーム・UI/UX・CI要件 |

## 0.2 適用区分と Tier 方針（`project-context.md` 整合）

> **適用区分**
> - `MUST`：必須要件（未達時はリリース・完了判定不可）
> - `CONDITIONAL`：該当機能・構成を採用する場合に必須
> - `SHOULD`：推奨要件（原則実施。不要な場合は理由を記録）
> - `DEFERRED`：本 PoC（`security_tier: lean` / 固定費ゼロ制約）では**導入を後回し（最小代替で可）**。本番移行時に `MUST` へ昇格

現在のプロジェクト設定（[`.agents/rules/project-context.md`](../.agents/rules/project-context.md)）：
- **`security_tier`**: `lean`（個人開発 PoC / 常時課金・固定費リソース回避）
- **型共有方針**: `ts-fullstack`（[ADR-0001](./adr/0001-tech-stack.md)）に基づき、FE・BE 間の **Zod スキーマ・型共有（モノレポ）を第一選択**とし、外部公開 API や OpenAPI 契約が必要になった場合のみ `openapi-typescript` / `openapi-fetch` を採用する。
- **オリジン構成**: 原則 **CloudFront 同一オリジン配信**（`/api/*`）。クロスオリジン API を利用する場合のみ CORS 関連設定を適用する。

## 0.3 非対象・セキュリティ境界の前提（BE / Infra 標準で担保）

以下はバックエンド（Lambda / API Gateway）およびインフラ（CloudFront / S3 / CDK）側が最終責任を持つ領域であり、フロントエンドの実装だけでセキュリティ境界とみなしてはなりません。

- **通信・ヘッダー**：TLS強制、HSTS、HTTP→HTTPSリダイレクト、CORS設定、各種セキュリティヘッダー（CSP / `X-Content-Type-Options` / `Referrer-Policy`）出力は CloudFront Response Headers Policy / API 側の責務。
- **IP制限・アクセス制御**：`ArrangerForm` の接続元 IP 制限は CloudFront Functions（または API Gateway Authorizer）の責務。
- **認可・インジェクション**：サーバーサイド認可（JWT検証・RBAC/ABAC）および DB / OS インジェクション対策はバックエンドの責務。FE のボタン非表示やルートガードは UX 制御に過ぎない。
- **入力検証**：最終防壁はバックエンドの Zod 検証。FE の検証は UX 向上および一次チェック。
- **重複排除・レートリミット・ボット防御**：API の回数制限・重複排除・WAF 防御はサーバー／インフラ側の責務。FE のボタン無効化は誤操作防止のみ。
- **ファイル検証**：`OperateUI` での PDF アップロード等の MIME / マジックバイト検証、ウイルススキャン、非公開 S3 配信はバックエンド／ストレージ側の責務。

## 0.4 標準技術スタック

AIエージェントおよび開発チームが迷わず実装できるよう、以下の共通スタックを採用する（UIコンポーネント / スタイルはプロジェクト決定前につき保留）。

| 領域 | 標準技術 | 備考 |
| :--- | :--- | :--- |
| 言語 / フレームワーク | **TypeScript**（`strict: true`） / **React** | `ts-fullstack`（FE/BE/IaC 統一） |
| ビルドツール | **Vite** | 開発サーバー・本番バンドル・ソースマップ制御 |
| パッケージマネージャ | **pnpm** | ロックファイル厳格固定（`--frozen-lockfile`） |
| 認証（OIDC・`C` のみ） | **`oidc-client-ts`**（+ 必要に応じ `react-oidc-context`） | Cognito 連携 / Authorization Code + PKCE / インメモリ保持 |
| フォーム / バリデーション | **React Hook Form** + **Zod** | `@hookform/resolvers` 連携。FE・BE でスキーマ共有 |
| API通信 / 型共有 | **標準 `fetch`** + **共有 Zod スキーマ・型**（または `openapi-typescript` / `openapi-fetch`） | パス直書き禁止・APIクライアント層に集約 |
| APIキャッシュ / 状態 | **TanStack Query** | リトライ制御・ログアウト時キャッシュ破棄 |
| PDF表示（`B` のみ） | **`pdfjs-dist`** 等（埋め込み PDF ビューア） | 署名付きURL表示・全ページ閲覧検知 |
| HTMLサニタイズ | **DOMPurify** | リッチテキスト許可時のみ（条件付き） |
| Linter / Formatter | **ESLint** + **Prettier** | セキュリティ・React・a11y ルールを CI で強制 |
| Unitテスト | **Vitest + React Testing Library** | CI で自動実行 |
| E2Eテスト | **Playwright** | CI で自動実行（`+ @axe-core/playwright` 推奨） |
| 計装・トレーサビリティ | **OpenTelemetry**（W3C Trace Context） | `lean` では `DEFERRED`（構造化ログと互換設計） |
| UIコンポーネント / スタイル | *保留（プロジェクト単位で決定）* | 本ドキュメントでは固定しない |

---

# 第1章：基盤・CI/CD 構築要件（Bootstrap / Platform）

> **運用ルール**：プロジェクト初期構築および共通基盤・CI の変更時のみ参照します。一度コードや設定ファイルに落とし込んだ要件は、日々の機能実装フェーズではコンテキストから外し、共通層（`useAuth` / APIクライアント / ESLint / CI）経由で利用します。

## 1.1 認証・セッション基盤（対象：`C. OperateUI` のみ）

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `SEC-A01` | 認証基盤の選定と抽象化 | `MUST` | `C` | ログイン・認証機能のスクラッチ実装は禁止し、Amazon Cognito（本番は Entra ID 外部 IdP 連携）を採用する。コンポーネントからベンダー固有 SDK を直接呼ばず、`oidc-client-ts` と薄い抽象化層（`useAuth`）を介する。 | `Review` |
| `SEC-A02` | 認証フローの標準化 | `MUST` | `C` | OAuth 2.0 / OIDC 連携では **Authorization Code Flow + PKCE** を必須とし、Implicit Flow / ROPC Grant は禁止する。 | `Review` |
| `SEC-A03` | トークンのインメモリ保持とセッション復元 | `MUST` | `C` | アクセストークンは原則インメモリ保持とし、`oidc-client-ts` では `InMemoryWebStorage` を明示指定する（`localStorage` / `sessionStorage` への長期保持は禁止）。リロード時復元はサイレント認証または Refresh Token Rotation 対応リフレッシュトークンを用いる。 | `Unit` / `Review` |
| `SEC-A04` | トークン送信先のオリジン限定 | `MUST` | `C` | API 呼び出しは `Authorization: Bearer <token>` ヘッダーで送信し、トークン付与先は信頼済みの自社 API オリジンのみに限定する。 | `Unit` / `Review` |
| `SEC-A05` | OIDC CSRF/リプレイ対策と URL クリーンアップ | `MUST` | `C` | `state`・`nonce` の生成・検証を必須とし、コールバック処理後は `history.replaceState` 等で URL から `code`・`state` を除去する。API 認証は Bearer のみを用い、Cookie 認証併用（`credentials: 'include'`）を禁止する。 | `E2E` / `Review` |
| `SEC-A07` | 認証状態確定前の保護と 401 制御 | `MUST` | `C` | 認証状態確定前に保護画面の描画や認証済み API 呼び出しを行わない（Fail-Closed）。`401 Unauthorized` 受信時はクライアントキャッシュを破棄し再認証画面へ遷移させる。 | `Unit` / `E2E` |
| `SEC-A08` | タイムアウト・ログアウト時のキャッシュ破棄 | `MUST` | `C` | 操作タイムアウトまたはトークン期限切れ時は安全にセッションを破棄し再認証画面へ遷移する。明示的ログアウト時は IdP 側セッション無効化（RP-Initiated Logout 等）と**インメモリ状態・TanStack Query キャッシュの完全破棄**を行う。 | `Unit` / `E2E` |

## 1.2 APIクライアント・通信基盤

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `DEV-02` | APIクライアントの一元管理と型共有 | `MUST` | `All` | API パスをコンポーネント内にハードコーディングせず専用 API クライアント層に集約する。本プロジェクトでは `ts-fullstack` に沿い**共有 Zod スキーマ・型**（外部契約が必要な場合は `openapi-typescript` / `openapi-fetch`）で型安全通信とゾンビ API 混入防止を保証する。 | `TypeScript` / `Review` |
| `OPS-01` | エラーハンドリングの共通化 | `MUST` | `All` | ネットワークエラー、サーバーエラー（5xx）、バリデーションエラー（4xx）のハンドリングを API クライアント層・ErrorBoundary 等で共通化する。 | `Unit` / `Review` |
| `SEC-C01` | レートリミット超過エラーのハンドリング | `MUST` | `All` | `429 Too Many Requests` 受信時に検知し、再試行待ち時間（`Retry-After` 等）の案内を表示する。クロスオリジン API から `Retry-After` を参照する場合（`CONDITIONAL`）は API 側の `Access-Control-Expose-Headers` と整合させる。 | `Unit` |
| `DEV-08` | 自動リトライと再送プロンプト | `MUST` | `All` | 通信一時切断・タイムアウトに備え再試行機構または安全な再送プロンプトを実装する。**自動リトライは安全なメソッド（GET 等）または `Idempotency-Key`（`SEC-C03`）併用時のみ**許可し、非冪等 POST の二重登録を防止する。 | `Unit` / `Review` |

## 1.3 ビルド・サプライチェーン・CIゲート

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `SEC-D01` | シークレット漏洩防止 | `MUST` | `All` | `VITE_*` 等ビルド時埋め込み変数に秘密鍵・内部 API キー・クライアントシークレットを絶対に格納しない。リポジトリ・CI にシークレットスキャンを導入する。 | `CI` / `Review` |
| `SEC-D02` | ロックファイル固定 | `MUST` | `All` | `pnpm-lock.yaml` を厳格管理し、CI では `pnpm install --frozen-lockfile` を必須とする。 | `CI` |
| `SEC-D03` | インストール時スクリプトの実行制限 | `SHOULD` | `All` | サプライチェーン攻撃低減のため、`postinstall` 等の実行制限を検討する。 | `CI` / `Review` |
| `SEC-D04` | SCA と安全な依存更新運用 | `MUST`（更新運用は `DEFERRED`） | `All` | CI に SCA（`npm audit` / Trivy 等）を組み込み重大脆弱性を検知する。PR 自動作成＋クールダウン期間の依存更新自動化は本番昇格時（`DEFERRED`）に必須化する。 | `CI` |
| `SEC-D05` | SAST の導入と CI/CD ゲート化 | `MUST` | `All` | SAST（Semgrep / CodeQL 等）・SCA・シークレットスキャンを GitHub Actions に組み込み、重大検出時はマージ・デプロイを自動ブロックする。 | `CI` |
| `SEC-D06` | 本番ビルド保護とソースマップ非公開 | `MUST` | `All` | 本番配信成果物に `.map` を含めて公開しない（監視連携時は非公開アップロード）。開発用モック・認証バイパス・デバッグフラグが本番ビルドに混入しないことを保証する。 | `CI` / `Review` |
| `SEC-D07` | CSP 適合実装 | `MUST` | `All` | CloudFront の CSP（Content-Security-Policy）と両立するため、不要なインラインスクリプトや動的評価を避ける（`B` の PDF ビューア Worker も含む）。 | `E2E` / `CI` |
| `SEC-D08` | 外部スクリプト読み込み時の SRI 付与 | `CONDITIONAL` | `All` | 原則 JS / CSS は自前バンドル・セルフホストする。やむを得ず外部 CDN から読み込む場合は Subresource Integrity（SRI）を付与する。 | `Review` |
| `SEC-D09` | 未使用コード・アセットの定期棚卸し | `SHOULD` | `All` | 未使用コード検出やバンドル解析で不要な API 関数・依存パッケージを定期検知し攻撃面を最小化する。 | `Review` |
| `DEV-09` | Linter の導入と CI/CD 連携 | `MUST` | `All` | **ESLint**（React・TypeScript・セキュリティ・a11y 系ルール）を導入し、CI で自動検証・マージブロックを行う。 | `CI` |
| `DEV-10` | フォーマッタの導入と CI/CD 連携 | `MUST` | `All` | **Prettier** を導入し、CI でコードスタイル統一を自動検証する。 | `CI` |

## 1.4 監視・トレーサビリティ基盤（`lean` では最小構成・多くは `DEFERRED`）

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `OPS-02` | エラー監視連携とテレメトリの PII スクラビング | `DEFERRED`（PII非送信原則は `MUST`） | `All` | 外部エラー監視ツール（有料 SaaS 等）へのスタックトレース送信は PoC では後回し可。ただし外部送信を導入する際は、**PII の自動送信を無効化**し送信前スクラビング（フォーム値・URL・Cookie・`Authorization`・PII 除外）を必須とする。 | `Review` |
| `OPS-03` | OpenTelemetry によるトレースコンテキスト伝播 | `DEFERRED` | `All` | 本番移行時はベンダーフリーな OpenTelemetry（W3C Trace Context: `traceparent` / `tracestate`）を標準採用し、独自 `X-Request-ID` の二重生成を避ける。クロスオリジン API 利用時のみ `propagateTraceHeaderCorsUrls` と CORS 設定を整合させる。 | `Review` |
| `OPS-04` | インフラ側リクエスト ID の補助記録 | `SHOULD` | `All` | API Gateway / CloudFront 等が返すリクエスト ID（例：`x-amzn-requestid`）がある場合、エラー調査補助としてクライアントログ・エラー報告へ記録する。 | `Review` |
| `OPS-05` | エンドツーエンドログ設計（PII マスキング） | `MUST`（`trace_id` 連携は `DEFERRED`） | `All` | 構造化ログ設計を意識し、ログ内への機密情報・個人情報（PII）の平文出力を徹底除外・マスキングする。`trace_id` / `span_id` 連携は `OPS-03` 導入時に必須化する。 | `Review` |
| `OPS-06` | パフォーマンスモニタリング | `DEFERRED` | `All` | Web Vitals や送信レイテンシ計測の定常モニタリングは本番移行時に導入を検討する。 | `N/A`（PoC） |

## 1.5 デザインシステム・共通UI基盤

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `UI-01` | デザインシステムの標準化 | `MUST` | `All` | カラーパレット、タイポグラフィ、スペーシング（8pt グリッド等）を標準化し画面全体で統一感を保持する。 | `Review` |
| `UI-02` | UI 部品のコンポーネント化 | `MUST` | `All` | ボタン、入力フィールド、モーダル、ダイアログ等の共通部品をコンポーネント化する。 | `Review` |
| `UI-11` | フォーカストラップの実装 | `MUST` | `All` | モーダル・ダイアログ展開時にフォーカスが外部へ漏れないフォーカストラップを**共通部品に内包**する。 | `Unit` / `E2E` |

---

# 第2章：機能実装ガードレール（Feature Implementation）

> **運用ルール**：画面・フォーム・フックの実装時に毎回守るべき規約です。日常実装では、本セクションを凝縮した [`.agents/rules/frontend-guardrails.md`](../.agents/rules/frontend-guardrails.md) を常時参照し、詳細が必要な ID のみ本書へ戻ります。

## 2.1 絶対禁止事項（Hard Constraints / NEVER）

- **`[SEC-A03]`**（`C`）：アクセストークンを `localStorage` / `sessionStorage` に保存しない。
- **`[SEC-A05]`**（`C`）：API 通信で `credentials: 'include'` を使用しない。
- **`[SEC-B02]`**（`All`）：`dangerouslySetInnerHTML` / `innerHTML` / `eval` / `new Function` を使用しない。
- **`[SEC-B07]`**（`All`）：URL（クエリ・フラグメント）や本番 `console` に PII・トークンを露出させない（**例外：`ConsentForm` の同意URL初回トークンは `SEC-B12` の保護条件を満たすこと**）。
- **`[SEC-B08]`**（`All`）：ユーザー向けエラー画面にスタックトレースや内部エラー詳細を表示しない。
- **`[DEV-07]`**（`All`）：Web Storage 一時保存に認証情報・PII を含めない。
- **`[DEV-08]`**（`All`）：非冪等な POST 等を `Idempotency-Key` なしで自動リトライしない。
- **`[SEC-D01]`**（`All`）：`VITE_*` に秘密鍵・内部 API キー・クライアントシークレットを格納しない。

## 2.2 フォーム・画面実装要件（必須・推奨）

### 入力・クライアント脆弱性対策

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `SEC-B01` | スキーマ検証の実施 | `MUST` | `All` | **Zod** を用いたホワイトリスト形式の厳格な型・形式チェックを実施する（最終防壁は BE 検証）。 | `Unit` / `TypeScript` |
| `SEC-B03` | 危険な URL スキームの禁止 | `MUST` | `All` | ユーザー入力や外部データ由来の URL を `<a href>` や `window.location` に渡す際は `http:` / `https:` のみ許可する。 | `Unit` / `Review` |
| `SEC-B04` | Open Redirect 対策 | `MUST` | `C`（該当時は `All`） | ログイン後リダイレクト先（`returnTo` 等）は同一オリジン相対パスまたは明示的許可リストのみ許可する。 | `Unit` / `Review` |
| `SEC-B05` | 外部リンク・別タブ遷移の安全性 | `MUST` | `All` | `target="_blank"` や `window.open` 使用時は `rel="noopener noreferrer"` 相当を適用する。 | `ESLint` |
| `SEC-B06` | 機密入力欄の属性制御 | `MUST` | `All` | 機密性の高い入力欄には適切な `type` と `autocomplete`（`one-time-code`, `off` 等）を設定し意図しない保存・平文露出を防ぐ。 | `Review` |
| `SEC-B07` | URL・コンソールへの PII 露出禁止 | `MUST` | `All` | URL に PII・トークンを含めない（**`B` の同意URLトークンは `SEC-B12` の例外規定を適用**）。本番ビルドで `console` へ PII・トークンを出さない。 | `ESLint` / `Review` |
| `SEC-B08` | エラー画面への内部情報非露出 | `MUST` | `All` | ユーザー向けエラー画面にはスタックトレースやサーバー内部詳細を出さず、`DEV-06` の汎用メッセージを表示する。 | `Unit` / `Review` |
| `SEC-B10` | プロトタイプ汚染対策 | `MUST` | `All` | 外部データの安全でない動的オブジェクトマージを禁止し、Zod パースまたは安全な標準構文を用いる。 | `ESLint` / `CI` |
| `SEC-B12` | 同意URLトークン・S3署名付きURLの保護 | `MUST` | `B` | `SEC-B07` の例外として SMS 同意 URL に含まれる初回トークンは、**アプリロード直後にインメモリ保持へ移し `history.replaceState` 等で URL から除去**する（`Referrer-Policy: no-referrer` と併用）。S3 署名付き URL は永続ストレージ・ログへ記録しない。 | `E2E` / `Review` |

### 送信制御・誤操作防止

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `SEC-C02` | 入力・送信操作の間引き制御 | `MUST` | `All` | 検索・リアルタイム検証等にはデバウンス / スロットリングを適用する。 | `Unit` / `Review` |
| `SEC-C03` | 冪等性と多重サブミット防止 | `MUST` | `All` | 重要な作成・更新・同意フォームでは `Idempotency-Key`（UUID 等）を付与する。**通信リトライ時は同一キーを再利用し、入力内容変更時・送信成功後の新規送信時はキーを再生成**する。ボタン無効化（`UI-12`）は誤操作防止の UX 対策に留める。 | `Unit` / `Review` |

### 開発品質・保守性

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `DEV-01` | 標準フォームライブラリとバリデーション | `MUST` | `All` | **React Hook Form** + **Zod**（`@hookform/resolvers`）で型安全なフォーム構造を構築する。 | `TypeScript` / `Unit` |
| `DEV-03` | UI とロジックの分離 | `SHOULD` | `All` | プレゼンテーション層とロジック（カスタムフック）を分離する。 | `Review` |
| `DEV-04` | ユニットテストの実施 | `MUST` | `All` | Component / Hook 単位の Unit テスト（**Vitest + React Testing Library**）を実施する。 | `Unit` / `CI` |
| `DEV-05` | E2E テストの実施 | `MUST` | `All` | 主要なフォーム送信・業務シナリオの E2E テスト（**Playwright**）を実施する。 | `E2E` / `CI` |
| `DEV-06` | メッセージの外部化・一元管理 | `MUST`（PoCは定数ファイル集約可） | `All` | UI テキスト、バリデーション・API エラーメッセージをコンポーネントから分離し一元管理する。PoC では多言語 i18n 基盤ではなく専用定数ファイル（例：`messages.ts`）への集約で充足とする。 | `Review` |
| `DEV-07` | 離脱防止・一時保存 | `SHOULD` | `All` | 入力途中の離脱警告（`beforeunload` 等）を検討する。Web Storage へ一時保存する場合は **認証情報・PII を除外対象**として明示定義し、送信完了・ログアウト時に必ず削除する。 | `Unit` / `Review` |

### UI/UX・アクセシビリティ

| ID | 要件名 | 区分（`lean`） | 対象 | 内容 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `UI-03` | レスポンシブ Web デザイン | `MUST` | `All` | PC・タブレット・スマートフォン（特に `B` はスマホ主体）で最適表示・操作できるようにする。 | `E2E` / `Review` |
| `UI-04` | 視線誘導と余白設計 | `SHOULD` | `All` | 視覚的ノイズを減らし、適切な余白（ホワイトスペース）で重要情報への視線誘導を行う。 | `Review` |
| `UI-05` | リアルタイム入力フィードバック | `SHOULD` | `All` | フォーカス外れ（blur）等のタイミングで入力エラーを即座に判別できるようにする。 | `Unit` / `Review` |
| `UI-06` | 送信状態の視覚化 | `MUST` | `All` | 送信・処理中はローディングインジケーター等を表示する。 | `Unit` / `E2E` |
| `UI-07` | WCAG 2.1 Level AA 準拠 | `MUST` | `All` | WCAG 2.1 Level AA 準拠のアクセシビリティ設計を行う（具体基準は `UI-08〜11`）。 | `E2E`（axe） / `Review` |
| `UI-08` | カラーコントラスト保持 | `MUST` | `All` | テキストと背景のカラーコントラストを 4.5:1 以上に保つ。 | `E2E`（axe） |
| `UI-09` | キーボード操作とセマンティクス | `MUST` | `All` | Tab 操作のみで全フォーム要素へアクセス可能にし、適切な `aria-label`・HTML セマンティクスを適用する。 | `ESLint` / `E2E` |
| `UI-10` | スクリーンリーダー対応 | `MUST` | `All` | 送信失敗・バリデーションエラー発生時に `aria-live` 属性を適用する。 | `Unit` / `E2E` |
| `UI-12` | 多重サブミット防止（UX） | `MUST` | `All` | 送信ボタンは押下と同時に即座に `disabled` へ遷移させる（BE 重複排除は `SEC-C03` 参照）。 | `Unit` / `E2E` |
| `UI-13` | エラー時のフォーカス自動移動 | `SHOULD` | `All` | 送信エラー時は最初のエラー項目またはエラーサマリーへ自動フォーカス移動する。 | `Unit` / `Review` |
| `UI-14` | 認証状態・ログアウト結果の視覚化 | `SHOULD` | `C` | ログイン状態・必要に応じたユーザー識別情報（共有端末時はマスキング考慮）を表示し、ログアウト完了を明示する。 | `E2E` / `Review` |
| `UI-15` | PDF埋め込み表示と全ページ閲覧検知 | `MUST` | `B` | 複数対象ドキュメント PDF をスマートフォン画面でも閲覧可能な埋め込みビューアで表示し、**すべての PDF の最終ページ／最下部まで閲覧したことを検知するまで同意チェックボックスを無効化**する。 | `Unit` / `E2E` |

## 2.3 条件付き要件（CONDITIONAL）

該当する機能・構成を採用する場合に**必須（`MUST`）**となる要件です。

| ID | 要件名 | 発動条件 | `consent-hub` での該当有無 | 検証手段 |
| :--- | :--- | :--- | :--- | :--- |
| `SEC-A06` | 重要操作時の再認証（Step-up 認証） | 権限変更・重大設定変更等の重要操作が設計上定義された場合 | 該当時 `C` のみ | `E2E` / `Review` |
| `SEC-B09` | リッチテキスト入力の制限とサニタイズ | HTML / Markdown 等のリッチテキスト入力を業務上許可する場合 | 原則非採用（採用時は **DOMPurify** 必須） | `Unit` / `Review` |
| `SEC-B11` | ファイルアップロードの一次制御 | ファイル添付を伴うフォームを実装する場合 | `C`（PDFアップロード）で該当（サイズ・拡張子の一次制限） | `Unit` / `E2E` |
| `SEC-C04` | ボット対策連携 | 未認証の公開フォーム等で自動送信リスクが高い場合 | PoC は IP制限 / 256bit トークンで保護。本番公開リスクに応じて検討 | `Review` |

---

# 第3章：検証・充足確認基準（Verification & Audit）

> **運用ルール**：実装・テスト完了後および PR レビュー時に、実装時とは別コンテキスト（レビュー役）で充足確認を行うためのチェックリストです。

## 3.1 機械検証ゲート（CI / ローカルコマンド）

以下のツール・テストがすべてパスしていることを確認し、結果を証跡とする。

1. **依存固定・静的解析**：`pnpm install --frozen-lockfile` / `tsc --noEmit` / ESLint（`SEC-B02`, `SEC-B05`, `SEC-B07`, `SEC-B10`, `UI-09`）/ Prettier（`DEV-09`, `DEV-10`）
2. **セキュリティ診断（CI）**：シークレットスキャン（`SEC-D01`）/ SCA（`SEC-D04`）/ SAST（`SEC-D05`）/ DAST（OWASP ZAP）
3. **ビルド検証**：本番ビルドに `.map`・開発用モックが混入しないこと（`SEC-D06`）
4. **自動テスト**：Vitest + RTL（`DEV-04`）/ Playwright（`DEV-05`、`SEC-A05/07/08`、`SEC-B12`、`UI-03/06/07〜12/15`）

## 3.2 AIコードレビュー観点（機械検知できないロジック）

実装後に別コンテキストで差分を確認し、以下の観点で要件IDごとの充足判定（`PASS` / `FAIL` / `DEFERRED` / `N/A`）と証跡（ファイルパス・テスト名）を記録する。

- [ ] **`[SEC-A01〜A08]`**（`C` のみ）：`useAuth` 抽象化、Auth Code + PKCE、`InMemoryWebStorage`、送信先オリジン限定、`credentials: 'include'` 不使用、Fail-Closed、401/ログアウト時のキャッシュ完全破棄ができているか。
- [ ] **`[SEC-B03 / B04 / B06]`**：動的URLの `http:`/`https:` 検証、リダイレクト先の同一オリジン相対パス検証、機密入力の `type`/`autocomplete` 設定があるか。
- [ ] **`[SEC-B07 / B08 / DEV-07]`**：PII・トークン・内部エラー詳細が URL・`console`・Web Storage 一時保存・エラー画面に露出していないか。
- [ ] **`[SEC-B12]`**（`B` のみ）：同意 URL トークンがロード直後に URL から除去（`history.replaceState`）されインメモリ保持されているか。S3 署名付き URL がログ・永続ストレージに残らないか。
- [ ] **`[SEC-C03 / DEV-08]`**：`Idempotency-Key` が「リトライ時再利用・入力変更/成功後は再生成」になっているか。非冪等 POST の自動リトライがないか。
- [ ] **`[DEV-02 / DEV-06]`**：API パスの直書きがなく共有スキーマ/クライアント経由か。メッセージが定数ファイル等に分離されているか。
- [ ] **`[OPS-01 / OPS-05]`**：4xx/5xx/Network エラーが共通ハンドリングされ、ログに PII が平文出力されないか。
- [ ] **`[UI-15]`**（`B` のみ）：すべての対象 PDF の最終ページ到達検知まで同意チェックボックスが無効化されているか。

---

## Citations

- [docs/requirements.md](./requirements.md)
- [docs/architecture.md](./architecture.md)
- [docs/adr/0001-tech-stack.md](./adr/0001-tech-stack.md)
- [.agents/rules/project-context.md](../.agents/rules/project-context.md)
- [React spaフォーム要件定義（Google ドキュメント）](https://docs.google.com/document/d/1-dFJhYAxeSmLy6WxOwSHJbp5C-Bdm_CxIJ9XtRBy_Cg/edit?usp=drivesdk)

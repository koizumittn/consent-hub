# Frontend Implementation Guardrails (consent-hub)

本ルールは機能実装時の常時ロード用ガードレールです。
詳細仕様・基盤/CI構築・監査チェックリスト（全要件ID）は [`docs/frontend-standards.md`](../../docs/frontend-standards.md) を参照してください。

## Target UIs & Auth Boundaries
- **`A. ArrangerForm`**（手配フォーム）：ログインなし（CloudFront Functions IP 制限）。`SEC-A*` 非対象。
- **`B. ConsentForm`**（同意フォーム）：ログインなし（256bit 同意 URL トークン＋PDF閲覧検知）。`SEC-B12`, `UI-15` 必須。
- **`C. OperateUI`**（管理 UI）：OIDC（Cognito → 本番 Entra ID）。`SEC-A01〜A08` 必須。

## Stack & Shared Layers
- React + TypeScript (`strict: true`) + Vite + pnpm
- Form: React Hook Form + Zod (`@hookform/resolvers`) — BE との共有スキーマを使用 `[SEC-B01, DEV-01]`
- API: 専用 API クライアント層経由のみ（パス直書き禁止） / 状態: TanStack Query `[DEV-02]`
- Auth（`C` のみ）: 共通 `useAuth` フック経由のみ（IdP SDK 直接呼出禁止） `[SEC-A01]`
- UI テキスト・エラーメッセージ: コンポーネントから分離し定数ファイル等へ集約 `[DEV-06]`

## Hard Constraints (NEVER)
- **`[SEC-A03]`**（`C`）: トークンを `localStorage` / `sessionStorage` に保存しない
- **`[SEC-A05]`**（`C`）: API 通信で `credentials: 'include'` を使わない
- **`[SEC-B02]`**: `dangerouslySetInnerHTML` / `innerHTML` / `eval` / `new Function` を使わない
- **`[SEC-B07, DEV-07]`**: URL・`console`・Web Storage 一時保存に PII / トークンを露出させない（`B` の同意URL初回トークンは `[SEC-B12]` で即 URL 除去＋インメモリ保持）
- **`[SEC-B08]`**: エラー画面にスタックトレースや内部エラー詳細を表示しない
- **`[DEV-08]`**: 非冪等な POST 等を `Idempotency-Key` なしで自動リトライしない
- **`[SEC-D01]`**: `VITE_*` に秘密鍵・内部 API キー・クライアントシークレットを入れない

## Feature Checklist (MUST)
- **フォーム送信 `[SEC-C03, UI-06, UI-12]`**: `Idempotency-Key` 付与（リトライ時は同一キー再利用、入力変更/送信成功後は再生成）＋ボタン即 `disabled` ＋ローディング表示
- **URL・リンク `[SEC-B03, SEC-B04, SEC-B05]`**: 動的 URL は `http:`/`https:` のみ許可、`target="_blank"` は `rel="noopener noreferrer"`、リダイレクト先は同一オリジン相対パスのみ
- **PDF 同意 `[SEC-B12, UI-15]`**（`B` のみ）: 初回トークンはロード直後に `history.replaceState` で除去し、署名付き URL はログ/永続ストレージ非保存。全 PDF 最終ページ到達検知まで同意チェックを無効化
- **a11y・レスポンシブ `[UI-03, UI-07〜10]`**: WCAG 2.1 AA（スマホ対応、Tab 操作、コントラスト 4.5:1 以上、エラー時 `aria-live`）
- **テスト・完了確認 `[DEV-04, DEV-05, DEV-09, DEV-10]`**: Unit テストを追加し、完了前に型チェック・ESLint・Prettier・テストを通過させること

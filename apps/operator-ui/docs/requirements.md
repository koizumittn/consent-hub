# 要件定義書: C. 管理 UI（`OperatorUI`）

### 共通ドキュメント（参照必須）

- [全体要件定義書](../../../docs/requirements.md)（業務フロー・共通非機能要件・CI/CD）
- [用語集・アクター定義](../../../docs/glossary.md)（共通用語・ステータス）
- [データモデル](../../../docs/data-model.md)（`ConsentRequest` / `Document` / アクセスパターン）
- [アーキテクチャ設計書](../../../docs/architecture.md)（Cognito + Entra ID SSO・API Gateway・Lambda・DynamoDB・通知）

---

## 1. 概要・スコープ

- **対象アクター**: `Operator`（運用者）
- **責務**: 運用者認証（Cognito / 本番 Entra ID SSO）と連携し、`ConsentManagementService` の管理 API を通じて `ConsentRequest` の CRUD および `Document` のバージョン管理操作を行う UI を提供する。
- **対応機能 ID**: `FR-C01`, `FR-C02`, `FR-C03`（バックエンド API・DB・通知・認証基盤は `ConsentManagementService` の `FR-D01`〜`FR-D06`）
- **対象外**: 手配者・利用者向けの認証基盤、バウチャー実発行処理、`ArrangerForm` / `ConsentForm` 向け API の提供（`ConsentManagementService` の責務）。

---

## 2. ユースケース定義

### UC-C1: 運用者が同意依頼を確認・管理する
- **主アクター**: `Operator`
- **基本フロー**:
  1. `Operator` が管理 UI にログインする（本番は社内 Entra ID SSO、検証環境はテストアカウント）。
  2. 同意依頼一覧画面で `status` 等による絞り込み・検索を行い、対象の同意依頼を確認する。
  3. 詳細画面で手配内容・利用者情報・利用条件・同意情報（同意日時・対象ドキュメント（複数可）等）を参照、または新規作成・更新・削除（論理/物理は要確定）を行う。

### UC-C2: 運用者がドキュメントを登録・改定・無効化する
- **主アクター**: `Operator`
- **基本フロー**:
  1. `Operator` がドキュメント管理画面を開く。
  2. 新規のドキュメント PDF とメタデータ（ドキュメント名・種別・バージョン）を登録する。
  3. 必要に応じて新バージョンを登録し、既存バージョンの有効/無効ステータスを切り替える（過去の同意証跡に影響を与えないため、旧バージョン PDF・メタデータは不変のまま保持する）。

---

## 3. システムの振る舞い（EARS 記法）

### FR-C01: 認証連携

- **Ubiquitous**: `OperatorUI` は常に、未認証状態での管理画面アクセスを拒否し、認証フローへ誘導する。
- **Optional**: 本番環境で社内 Entra ID SSO が有効な場合、`OperatorUI` は認証ブローカー（Cognito）経由で SSO 認証を行い、アプリケーションコードの変更なしで動作する（`NFR-MIG1`）。
- **Optional**: 開発・検証環境および自動 E2E テスト環境では、`OperatorUI` は検証用テストアカウントでの認証を許可する（`DEV-2`）。

### FR-C02: 同意依頼管理画面

- **Event-driven**: `Operator` が一覧画面を開いたとき、`OperatorUI` は `ConsentManagementService` の管理 API から `ConsentRequest` の一覧（作成日時降順・ページネーション付き）および `status` 等による絞り込み結果を取得し表示する。
- **Event-driven**: `Operator` が詳細画面で操作（閲覧・作成・更新・削除）を行ったとき、`OperatorUI` は入力検証のうえで `ConsentManagementService` の管理 API を呼び出し、結果を画面に反映する。

### FR-C03: ドキュメント管理画面

- **Event-driven**: `Operator` が新規のドキュメント PDF を登録したとき、`OperatorUI` は入力・ファイル形式を検証して `ConsentManagementService` の管理 API へ送信し、登録結果を表示する。
- **Ubiquitous**: `OperatorUI` は常に、登録済みの `Document` バージョンに対する上書き編集や物理削除の操作を提供せず、改定時は新バージョン登録・旧バージョン無効化の操作を提供する（`NFR-OPS1`）。

---

## 4. 利用する `ConsentManagementService` API（概要）

コアエンティティ（`ConsentRequest` / `Document`）の所有権および API 実装は `ConsentManagementService` が担う（詳細は [consent-service/docs/requirements.md](../../consent-service/docs/requirements.md) / [data-model.md](../../../docs/data-model.md) / [architecture.md](../../../docs/architecture.md) を参照）。

- **本 UI が利用する管理 API（JWT 認証必須、詳細スキーマは今後 OpenAPI / Zod で定義）**:
  - `ConsentRequest` CRUD（一覧・検索/絞り込み・詳細・作成・更新・削除）
  - `Document` 管理（新バージョン登録・一覧・詳細・有効/無効切替）

---

## 5. 例外処理

| ID | 異常条件（If） | システムの振る舞い（Then） |
| :--- | :--- | :--- |
| **EX-C1** | 未認証またはセッション期限切れで管理 API が `401 Unauthorized` を返した場合 | 操作を中断し、ログイン画面へ誘導する。 |
| **EX-C2** | 存在しない `consentRequestId` / `documentId` が指定され `404 Not Found` が返った場合 | 対象データが見つからない旨のメッセージを表示し、一覧へ戻る導線を提示する。 |
| **EX-C3** | PDF 以外のファイルやサイズ上限超過ファイルが選択・アップロードされた場合 | アップロードを拒否し、エラー理由を表示する。 |
| **EX-C4** | 管理 API がエラーまたはタイムアウトを返した場合 | 入力値を保持したままエラーメッセージを表示し、再試行可能な状態にする。 |
| **EX-C5** | ログ出力処理が実行される場合 | PII（氏名、電話番号、メールアドレス等）を平文出力しない（`NFR-OPS2`）。 |

---

## 6. 今後の詳細化事項（TODO）

- 管理画面一覧の検索・絞り込み・ソート要件の確定（DynamoDB 制約とのすり合わせ）
- `ConsentRequest` の削除方式（論理削除 / 物理削除、証跡保持期間との整合）の確定
- 運用者の権限ロール（閲覧のみ / 編集可 / 管理者）の要否確定
- API リクエスト・レスポンススキーマ（Zod / OpenAPI）の定義
- PDF ファイルのアップロードサイズ上限・ウイルスチェック要否の確定

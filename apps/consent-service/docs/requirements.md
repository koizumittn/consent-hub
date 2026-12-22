# 要件定義書: D. 同意管理サービス（`ConsentManagementService`）

### 共通ドキュメント（参照必須）

- [全体要件定義書](../../../docs/requirements.md)（業務フロー・共通非機能要件・CI/CD）
- [用語集・アクター定義](../../../docs/glossary.md)（共通用語・ステータス）
- [データモデル](../../../docs/data-model.md)（`ConsentRequest` / `Document` / アクセスパターン）
- [アーキテクチャ設計書](../../../docs/architecture.md)（API Gateway・Lambda・DynamoDB・S3・Cognito・通知）

---

## 1. 概要・スコープ

- **対象利用元**: `ArrangerForm`（A）、`ConsentForm`（B）、`OperatorUI`（C）
- **責務**: 3 つの UI が利用するバックエンド API、データ永続化（DynamoDB）、対象ドキュメント PDF ストレージおよび配信（S3 署名付き URL）、外部通知（SMS / メール、および検証用モック切替）、認証・認可（Cognito / JWT 検証）を一元提供する。
- **対応機能 ID**: `FR-D01`, `FR-D02`, `FR-D03`, `FR-D04`, `FR-D05`, `FR-D06`
- **対象外**: 各 UI の画面描画・クライアント状態管理（A・B・C の責務）、バウチャーの実発行処理および外部バウチャー基盤との API 連携。

---

## 2. ユースケース定義

### UC-D1: 手配登録を受け付け、同意 URL を SMS 送信する
- **呼び出し元**: `ArrangerForm`
- **基本フロー**:
  1. 手配登録リクエストを受信し、入力スキーマを検証する。
  2. 暗号論的に安全な `ConsentToken` を生成し、SHA-256 ハッシュ値（`consentTokenHash`）を算出する。
  3. ステータス `PENDING`・有効期限（`tokenExpiresAt`）・現在有効な対象 `Document` のバージョン参照を含む `ConsentRequest` を保存する。
  4. 利用者の携帯電話番号宛に `ConsentUrl` を含む SMS を送信する（検証環境ではモック送信へ切替）。
  5. 手配完了レスポンスを返却する。

### UC-D2: トークンを検証し、手配内容と対象 PDF を配信する
- **呼び出し元**: `ConsentForm`
- **基本フロー**:
  1. リクエストの `ConsentToken` を SHA-256 ハッシュ化し、対象の `ConsentRequest` を検索する。
  2. トークンの存在・ステータス（`PENDING`）・有効期限（`tokenExpiresAt`）を検証する。
  3. 対象 `Document`（複数可）の S3 オブジェクトキーに対して短寿命の S3 署名付き URL を発行し、手配内容とあわせて返却する。

### UC-D3: 同意完了を原子的に記録し、運用者へメール通知する
- **呼び出し元**: `ConsentForm`
- **基本フロー**:
  1. リクエストの `ConsentToken` を検証する。
  2. 条件付き更新（`status == PENDING` かつ有効期限内）により、`status` を `CONSENTED`、`consentedAt` を UTC（ISO 8601）で原子的に記録する。
  3. 運用者宛に同意完了メールを送信する（検証環境ではモック送信へ切替）。
  4. 同意完了レスポンスを返却する。

### UC-D4: 認証済み運用者の管理操作を処理する
- **呼び出し元**: `OperatorUI`
- **基本フロー**:
  1. リクエストの JWT（Cognito 発行）を検証し、未認証・権限不足を拒否する。
  2. `ConsentRequest` の一覧・絞り込み・詳細・作成・更新・削除、または `Document` の新バージョン登録・一覧・詳細・有効/無効切替を実行し結果を返却する。

---

## 3. システムの振る舞い（EARS 記法）

### FR-D01: 同意依頼管理

- **Ubiquitous**: `ConsentManagementService` は常に、`ConsentRequest` のライフサイクル（`PENDING` / `CONSENTED` / `EXPIRED` / `CANCELLED`）および同意証跡をイミュータブルかつ検証可能な形で保持する（`NFR-OPS1`）。
- **Event-driven**: 同意完了リクエストを受信したとき、`ConsentManagementService` は `status == PENDING` かつ有効期限内であることを条件付き更新で原子的に検証し、`CONSENTED` への遷移と `consentedAt` の記録を行う。
- **Unwanted**: もし同一の `ConsentRequest` に対して複数の同意完了リクエストが同時到達した場合、`ConsentManagementService` は最初の 1 件のみ成功させ、後続のリクエストは競合エラー（`409 Conflict`）として拒否する。

### FR-D02: ドキュメント管理

- **Event-driven**: 管理 API から新規の `Document`（PDF とメタデータ）登録を受信したとき、`ConsentManagementService` は PDF 形式およびサイズ上限を検証し、非公開 S3 バケットへの保存・SHA-256 ハッシュ算出・メタデータ登録を行う。
- **Ubiquitous**: `ConsentManagementService` は常に、登録済みの `Document` バージョンに対する PDF・メタデータの上書きおよび物理削除を禁止し、`isActive` フラグの切替のみを許可する（`NFR-OPS1`）。
- **Event-driven**: 有効な `ConsentToken` による参照リクエストを受信したとき、`ConsentManagementService` は対象 `Document` ごとに短寿命の S3 署名付き URL を発行して返却する。

### FR-D03: 同意 URL 発行・検証

- **Ubiquitous**: `ConsentManagementService` は常に、256bit 相当の暗号論的乱数から `ConsentToken` を生成し、DB には SHA-256 ハッシュ値（`consentTokenHash`）のみを保存する（平文トークンは DB・ログのいずれにも保存しない、`NFR-SEC2`）。
- **Unwanted**: もし無効・存在しない・期限切れ（`EXPIRED`）・同意済み（`CONSENTED`）・キャンセル済み（`CANCELLED`）のトークンでアクセスされた場合、`ConsentManagementService` は手配内容や PDF URL を一切返却せず、状態に応じたエラーコードで拒否する（フェイルクローズ）。

### FR-D04: SMS 通知

- **Event-driven**: `ConsentRequest` の作成が完了したとき、`ConsentManagementService` は外部 SMS 基盤（AWS End User Messaging / SNS）経由で利用者の携帯電話番号宛に `ConsentUrl` を含む SMS を送信する。
- **Optional**: 開発・検証環境および自動 E2E テスト環境でモックモードが有効な場合、`ConsentManagementService` は外部 SMS 基盤へ送信せず、テスト検証可能なモック通知アダプタへ切り替える（`DEV-1`）。

### FR-D05: メール通知

- **Event-driven**: `ConsentRequest` が `CONSENTED` に遷移したとき、`ConsentManagementService` は外部メール基盤（Amazon SES）経由で運用者宛に同意完了メールを送信する。
- **Optional**: 開発・検証環境および自動 E2E テスト環境でモックモードが有効な場合、`ConsentManagementService` は外部メール基盤へ送信せず、テスト検証可能なモック通知アダプタへ切り替える（`DEV-1`）。

### FR-D06: 認証・認可

- **Ubiquitous**: `ConsentManagementService` は常に、管理 API（`OperatorUI` 向けエンドポイント）へのすべてのリクエストに対して Cognito 発行 JWT の署名・有効期限・発行者を検証し、未認証リクエストを `401 Unauthorized` で拒否する。
- **Ubiquitous**: `ConsentManagementService` は常に、手配登録 API に対する担当会社ごとの許可 IP（CIDR）制限と、すべての API におけるスキーマバリデーション（Zod）および PII マスキング済み構造化ログ出力を強制する（`NFR-SEC1`, `NFR-SEC3`, `NFR-OPS2`）。

---

## 4. データモデル・外部インターフェース

コアエンティティおよびアクセスパターン（`AP-1`〜`AP-8`）は [data-model.md](../../../docs/data-model.md) を参照。
API の具体的なエンドポイント・リクエスト／レスポンススキーマは、今後 `packages/contract/openapi.yaml` を単一の真実（SSOT）として定義する。

| 境界 | 役割 | 差し替え方針（`NFR-MIG2`） |
| :--- | :--- | :--- |
| **データ永続化** | `ConsentRequest` / `Document` の読み書き | Repository インターフェース経由で DynamoDB 実装を分離 |
| **PDF ストレージ** | PDF 保存・署名付き URL 発行 | Storage インターフェース経由で S3 実装を分離 |
| **通知基盤** | SMS / メール送信 | Gateway インターフェース経由で本番（SNS/SES）とモック（`DEV-1`）を切替 |
| **認証境界** | 管理 API の JWT 検証 | API Gateway JWT Authorizer + Cognito（本番 Entra ID SSO 連携時もコード無改修、`NFR-MIG1`） |

---

## 5. 例外処理

| ID | 異常条件（If） | システムの振る舞い（Then） |
| :--- | :--- | :--- |
| **EX-D1** | リクエストパラメータがスキーマバリデーションに違反した場合 | `400 Bad Request` を返却し、内部実装情報を含まない検証エラー詳細を返す。 |
| **EX-D2** | 管理 API へのリクエストが未認証または JWT 無効の場合 | `401 Unauthorized` を返却して処理を中断する（フェイルクローズ）。 |
| **EX-D3** | `ConsentToken` が不正・存在しない・期限切れ・同意済み・キャンセル済みの場合 | 業務データを一切返却せず、状態識別可能なエラーレスポンス（`404` / `409` / `410` 等）を返す。 |
| **EX-D4** | 同意完了時に条件付き更新が競合した場合（二重送信・状態変化済み） | `409 Conflict` を返却し、二重のメール通知を抑止する。 |
| **EX-D5** | SMS またはメールの外部通知送信が失敗した場合 | 構造化ログにエラー（PII マスク済み）とリクエスト ID を記録し、適切なエラー応答または再送可能な状態を保つ（詳細ポリシーは TODO で確定）。 |
| **EX-D6** | 予期しない内部エラーが発生した場合 | スタックトレースや機微情報をレスポンスに含めず、`500 Internal Server Error` と追跡用リクエスト ID のみを返却する（`NFR-SEC3 A10`）。 |

---

## 6. 今後の詳細化事項（TODO）

- `packages/contract/openapi.yaml` の初版定義（全エンドポイント・エラーコード体系・ページネーション形式）
- SMS 送信失敗時（手配登録後）およびメール送信失敗時（同意完了後）のリトライ・補償トランザクション方針の確定
- 検証環境・E2E テストにおけるモック通知の確認手段（メモリ/DB 保存＋検証専用取得エンドポイント、またはローカル/ステージング用確認機構）の確定
- 同意トークンの有効期限デフォルト値および期限切れ時（`EXPIRED`）の扱い（参照時判定かバッチ/TTL 併用か）の確定
- 署名付き URL の有効期限（例: 5分〜15分）と PDF サイズ上限の確定

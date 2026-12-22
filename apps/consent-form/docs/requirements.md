# 要件定義書: B. 同意フォーム（`ConsentForm`）

### 共通ドキュメント（参照必須）

- [全体要件定義書](../../../docs/requirements.md)（業務フロー・共通非機能要件・CI/CD）
- [用語集・アクター定義](../../../docs/glossary.md)（共通用語・ステータス）
- [データモデル](../../../docs/data-model.md)（`ConsentRequest` / `Document` 定義）
- [アーキテクチャ設計書](../../../docs/architecture.md)（トークン保護・PDF 配信・署名付き URL）

---

## 1. 概要・スコープ

- **対象アクター**: `Recipient`（利用者）
- **責務**: SMS で通知された `ConsentUrl` を通じて手配内容と対象ドキュメント PDF（複数可）を**スマートフォン主体**で閲覧させ、全ドキュメントの全文閲覧検知後に同意を受け付け、`ConsentManagementService` API 経由での同意記録・運用者メール通知をトリガーする。
- **対応機能 ID**: `FR-B01`, `FR-B02`, `FR-B03`, `FR-B04`（同意記録・メール通知は `FR-D01`, `FR-D05`）
- **対象外**: 利用者アカウント管理・マイページ・ログイン機能、同意内容の事後編集・キャンセル操作。

---

## 2. ユースケース定義

### UC-B1: 対象ドキュメントを閲覧し、同意する

- **主アクター**: `Recipient`
- **事前条件**: `Recipient` が有効な `ConsentToken` を含む `ConsentUrl` を受信しており、対象の `ConsentRequest` が `PENDING` かつ有効期限内である。
- **基本フロー**:
  1. `Recipient` がスマートフォン等で `ConsentUrl` を開く。
  2. `ConsentForm` が `ConsentToken` を用いて `ConsentManagementService` から手配内容と対象ドキュメント PDF（1 件以上）の取得先を取得する。
  3. `Recipient` が埋め込み PDF ビューアですべての対象ドキュメント PDF を最終ページ（最下部）まで閲覧する。
  4. `ConsentForm` が全ドキュメントの全文閲覧を検知し、同意チェックボックスを有効化する。
  5. `Recipient` がチェックを入れ、同意を送信する。
  6. `ConsentManagementService` が `status` を `CONSENTED` に更新し、同意日時（`consentedAt`）を記録したうえで運用者へメール通知を送信する。
  7. `ConsentForm` が同意完了画面を表示する。
- **事後条件**: `ConsentRequest` が `CONSENTED` に遷移し、再同意できない状態になっている。

---

## 3. システムの振る舞い（EARS 記法）

### FR-B01: 同意対象表示

- **Event-driven**: `Recipient` が `ConsentUrl` にアクセスしたとき、`ConsentForm` は URL に含まれる `ConsentToken` を `ConsentManagementService` へ送信し、対象の手配内容と対象ドキュメント PDF 情報（複数可）を取得して表示する。

### FR-B02: 状態別案内画面表示

- **Unwanted**: もし `ConsentToken` が無効・存在しない・期限切れ（`EXPIRED`）・すでに同意済み（`CONSENTED`）・キャンセル済み（`CANCELLED`）ならば、`ConsentForm` は同意操作を表示せず、状態に応じた適切な案内画面を表示する（`NFR-SEC2`）。

### FR-B03: ドキュメント閲覧検知

- **Ubiquitous**: `ConsentForm` は常に、スマートフォン（iOS Safari / Android Chrome の最新主要バージョン）での閲覧・操作を主軸としたモバイルファーストのレスポンシブ UI を提供する（`NFR-UX1`）。
- **Ubiquitous**: `ConsentForm` は常に、対象バージョンのすべてのドキュメント PDF を埋め込みビューア上でスクロール・拡大縮小可能な形で表示する。
- **State-driven**: すべての対象ドキュメント PDF について最終ページ（または最下部）の閲覧が検知される前の間、`ConsentForm` は同意チェックボックスおよび送信ボタンを無効状態に保つ。
- **Event-driven**: `Recipient` がすべての対象ドキュメント PDF を最終ページ（または最下部）まで閲覧したことを検知したとき、`ConsentForm` は同意チェックボックスを有効化する。

### FR-B04: 同意送信

- **State-driven**: 同意チェックボックスが未チェックの間、`ConsentForm` は同意送信ボタンを無効状態に保つ。
- **Event-driven**: `Recipient` が同意チェックボックスをチェックして送信したとき、`ConsentForm` は `ConsentManagementService` へ同意完了リクエストを送信し、成功後に同意完了画面を表示する。
- **Ubiquitous**: 同意完了時の `ConsentRequest` には、最低限「同意日時（`consentedAt`, UTC / ISO 8601）」「利用者情報（氏名、電話番号等）」「対象 `Document` の識別子リスト（`documents`: `documentId`, `documentVersion` の配列）」が含まれる（永続化は `FR-D01`、運用者メール通知は `FR-D05` で実行）。

---

## 4. データモデル（本サブシステムが扱う入出力）

コアエンティティ定義は [data-model.md](../../../docs/data-model.md) を参照。

| 区分 | 主な項目 | 備考 |
| :--- | :--- | :--- |
| **入力（URL）** | `ConsentToken` | 推測困難な高エントロピートークン（ログ出力禁止） |
| **表示用取得データ** | 手配内容（会社名・利用条件等）、対象 `Document` 情報（複数可）、各 PDF 取得用署名付き URL | `ConsentManagementService` API より取得 |
| **画面内部状態** | `viewedDocumentIds` / `hasScrolledAllToEnd`（各 PDF および全 PDF の全文閲覧済み状態）、`isAgreed`（同意チェック状態）、`consentState`（読み込み中 / 有効 / 同意済み / 期限切れ / 無効 等） | クライアント状態 |
| **送信データ** | `ConsentToken`、同意意思（チェック済み）、送信操作 | サーバー側で `PENDING` 状態を原子的に検証 |

---

## 5. 例外処理

| ID | 異常条件（If） | システムの振る舞い（Then） |
| :--- | :--- | :--- |
| **EX-B1** | `ConsentToken` が不正または存在しない場合 | 手配内容を一切表示せず、「無効な URL」案内画面を表示する。 |
| **EX-B2** | トークンが期限切れ（`EXPIRED`）の場合 | 同意操作を拒否し、「有効期限切れ」案内画面を表示する（TODO: 問い合わせ先文言の確定）。 |
| **EX-B3** | すでに同意済み（`CONSENTED`）の URL に再アクセスした場合 | 同意操作を表示せず、「同意済み」案内画面を表示する。 |
| **EX-B4** | 運用者によりキャンセル（`CANCELLED`）された URL にアクセスした場合 | 同意操作を表示せず、「キャンセルされた手続き」案内画面を表示する。 |
| **EX-B5** | PDF の読み込みに失敗した場合 | リトライ導線付きのエラーメッセージを表示し、同意チェックボックスは無効のままにする。 |
| **EX-B6** | 送信ボタンの連打または複数タブでの同時送信が発生した場合 | ボタンを無効化して重複送信を防ぎ、API 側の条件付き更新で二重同意を防止する。 |
| **EX-B7** | 署名付き URL の有効期限が閲覧中に切れた場合 | TODO: PDF 署名付き URL の再取得または再読み込み案内方針を確定する。 |

---

## 6. 今後の詳細化事項（TODO）

- 複数ドキュメント表示時の UI 方式（縦並び連続表示 / タブ切替 / アコーディオン等）および同意チェックの粒度（全ドキュメント一括チェックか、ドキュメント個別チェックか）の確定
- 1ページのみの短い PDF における閲覧検知条件（表示即完了か、最下部スクロール必須か）の確定
- 各状態別案内画面（無効・期限切れ・同意済み・キャンセル）の文言・問い合わせ先表示
- 同意完了画面での控え表示・ダウンロード要否の確定
- PDF 閲覧中の拡大縮小操作時にスクロール検知が誤発火しないか、実機（iOS Safari / Android Chrome）での検証基準

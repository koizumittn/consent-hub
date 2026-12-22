# データモデル & DynamoDB 適合性検討: consent-hub

## 1. 目的

本ドキュメントでは、`consent-hub` で扱う主要エンティティとアクセスパターンを整理し、第一候補である **Amazon DynamoDB（KVS / NoSQL）** で要件を無理なく満たせるかを精査する。

---

## 2. 主要エンティティ定義

### 2.1 ConsentRequest（同意依頼）

バウチャー手配に伴い作成され、利用者への同意 URL 発行から同意完了・期限切れ・キャンセルまでのライフサイクルおよび同意証跡を管理する中核エンティティ。

| 属性名 | 型 | 説明 |
| :--- | :--- | :--- |
| `consentRequestId` | string (ULID/UUID) | 一意の識別子 |
| `consentTokenHash` | string | 利用者向け同意 URL に付与するトークンのハッシュ値（平文トークンは DB に保存しない） |
| `tokenExpiresAt` | string (ISO 8601) | 同意 URL の有効期限 |
| `status` | enum | `PENDING`（同意待ち） / `CONSENTED`（同意済み） / `EXPIRED`（期限切れ） / `CANCELLED`（キャンセル） |
| `arranger` | object | 手配担当者情報（会社名、担当者名、メールアドレス等） |
| `recipient` | object | 利用者情報（氏名、携帯電話番号、メールアドレス等） |
| `voucher` | object | バウチャー情報。プロバイダー（Uber 等）や利用条件（`condition`: 利用開始日、終了日、上限金額、通貨/単位、備考等）を保持（詳細スキーマは今後定義） |
| `documents` | `Array<{ documentId: string, documentVersion: string }>` | 同意対象ドキュメントのリスト（1 件以上、`Document` 参照）。1 つの同意に対して複数ドキュメント（例: 契約書＋個人情報提供同意書）を許容する |
| `consentedAt` | string (ISO 8601) \| null | 同意日時（同意完了時に記録） |
| `createdAt` | string (ISO 8601) | 作成日時 |
| `updatedAt` | string (ISO 8601) | 更新日時 |

> [!NOTE]
> `Document` はバージョン単位で不変（登録後のメタデータ・PDF 上書きおよび物理削除を禁止し、改定時は新バージョンとして登録）として運用する。これにより、`ConsentRequest` 側では `documents` 配列内の `documentId` と `documentVersion` の参照のみで、複数ドキュメントに対する同意証跡を一意に識別できる。

### 2.2 Document（ドキュメント・バージョン管理）

運用者が登録・管理する同意対象の書面（契約書・個人情報提供同意書等の PDF）マスタ。各バージョンは不変（イミュータブル）として扱い、内容や名称の改定時は新バージョンとして登録する。

| 属性名 | 型 | 説明 |
| :--- | :--- | :--- |
| `documentId` | string (ULID/UUID) | ドキュメント系列の ID（またはバージョン単位の ID） |
| `documentType` | string | ドキュメント種別（例: `CONTRACT`, `PERSONAL_INFO`, `TERMS_OF_SERVICE`） |
| `documentName` | string | ドキュメント名 |
| `version` | string | バージョン（例: `1.0.0`, `2026-11-v1`） |
| `s3Key` | string | S3 上の PDF オブジェクトキー |
| `sha256` | string | PDF ファイルの整合性確認用ハッシュ（任意・推奨） |
| `isActive` | boolean | 現在有効（同意対象として利用可能）かどうか |
| `createdAt` | string (ISO 8601) | 登録日時 |
| `updatedAt` | string (ISO 8601) | 更新日時（`isActive` 切替時等） |

---

## 3. アクセスパターン一覧

| ID | 発生元 | 操作内容 | 検索キー / 条件 | ソート・ページネーション |
| :--- | :--- | :--- | :--- | :--- |
| **AP-1** | A. 手配フォーム | 同意依頼の新規作成 | — | — |
| **AP-2** | B. 同意フォーム | トークンによる手配内容・対象 PDF 情報の取得 | `consentTokenHash`（完全一致） | 単一取得 |
| **AP-3** | B. 同意フォーム | 同意完了へのステータス更新・証跡記録 | `consentRequestId`（条件付き更新: `status == PENDING`） | 単一更新 |
| **AP-4** | C. 管理 UI | 同意依頼一覧の取得（全件 / 新着順） | なし（または全件パーティション） | `createdAt` 降順、ページネーション |
| **AP-5** | C. 管理 UI | 同意依頼一覧のステータス別絞り込み | `status`（`PENDING`, `CONSENTED` 等） | `createdAt` 降順、ページネーション |
| **AP-6** | C. 管理 UI | 同意依頼の詳細取得・新規作成・更新・削除 | `consentRequestId`（完全一致） | 単一操作 |
| **AP-7** | C. 管理 UI / D. サービス内部 | 有効なドキュメント一覧・最新バージョンの取得 | `isActive` または `documentType` | `createdAt` / `version` 降順 |
| **AP-8** | C. 管理 UI | ドキュメントの新バージョン登録・有効/無効切替（`isActive` 更新）・バージョン一覧取得 | `documentId` / `version` | ページネーション |

---

## 4. DynamoDB 適合性評価（KVS で要件を満たせるか？）

### 4.1 結論

**現在の想定要件であれば、Amazon DynamoDB（Single Table Design または 2 テーブル構成 + GSI）で十分に満たせる。**
また、ブランチ単位で検証環境をデプロイ・破棄する要件や、PoC における固定費ゼロ要件に対して、DynamoDB のオンデマンド課金は最も相性が良い。

### 4.2 実現可能な理由と設計イメージ

以下のとおり、必要なアクセスパターンはすべて主キー（PK/SK）と少数の GSI で O(1) または効率的な Query として処理できる。

- **AP-2（トークン検索）**: `consentTokenHash` をキーとした GSI（または専用 Item）で一意取得可能。
- **AP-4 / AP-5（管理画面の一覧・ステータス別絞り込み）**:
  - ステータス別 GSI（例: `GSI1PK = STATUS#<status>`, `GSI1SK = <createdAt>#<consentRequestId>`）を設けることで、ステータスごとの新着順一覧・ページネーションが効率的に取得できる。
  - 全件一覧（AP-4）も `GSI2PK = TYPE#CONSENT_REQUEST`, `GSI2SK = <createdAt>#<consentRequestId>` で Query 可能（PoC〜中規模データ量であればホットパーティション問題も発生しない）。
- **AP-3（二重同意防止）**: DynamoDB の `ConditionExpression`（例: `attribute_exists(PK) AND #status = :pending`）により、アトミックに二重同意を防止できる。

### 4.3 DynamoDB が苦手とするケース（今後の注意点）

要件定義を進める中で、以下の要件が**必須**になる場合は RDB（Aurora / RDS / Neon 等）や検索エンジンの併用を再検討する必要がある。

1. **管理画面での自由文字列による部分一致検索（例: 「利用者名の一部」「会社名の一部」「備考欄」での横断検索）**
   - DynamoDB は `contains` フィルタスキャンになるため、件数が増えるとコスト・レイテンシが悪化する。
   - **回避策**: PoC〜数千件規模であればフロントエンド側絞り込みや件数限定の FilterExpression で実用上問題ないか、あるいは「電話番号（完全一致）」「ステータス」「日付範囲」など検索軸を絞った要件にする。
2. **任意カラムでの自由なソート（例: 上限金額順・五十音順・同意日時順を動的に切り替え）**
   - **回避策**: ソート軸を「作成日時降順（または同意日時降順）」に固定する。
3. **複数テーブル間の複雑な集計・JOIN レポート**
   - **回避策**: 同意依頼は `documents`（`documentId` / `documentVersion` の配列）を参照するシンプルな構成とし、詳細・一覧表示時は `Documents` の BatchGet またはキャッシュで解決する。データ量増加等で読み取り効率が課題になった場合のみ、表示用属性の非正規化を検討する。

---

## 5. テーブル構成案（2テーブル構成の例）

開発の分かりやすさ・型安全性を優先し、PoC ではエンティティごとにテーブルを分ける（または Single Table）構成を検討する。以下はシンプルな 2 テーブル構成の例。

### テーブル1: `ConsentRequests`

- **PK**: `CONSENT_REQUEST#<consentRequestId>`
- **GSI1（トークン検索用 / AP-2）**:
  - `GSI1PK`: `TOKEN#<consentTokenHash>`
- **GSI2（ステータス別・日時順一覧 / AP-5）**:
  - `GSI2PK`: `STATUS#<status>`
  - `GSI2SK`: `<createdAt>#<consentRequestId>`
- **GSI3（全件・日時順一覧 / AP-4）**:
  - `GSI3PK`: `ALL`
  - `GSI3SK`: `<createdAt>#<consentRequestId>`

### テーブル2: `Documents`

- **PK**: `DOC#<documentId>`
- **SK**: `VER#<version>`
- **GSI1（有効ドキュメント一覧 / AP-7）**:
  - `GSI1PK`: `ACTIVE#<true|false>`
  - `GSI1SK`: `<documentType>#<createdAt>`

# アーキテクチャ・認証・CI/CD 設計書: consent-hub

## 1. システム全体構成（AWS サーバーレス・低コスト設計）

`ts-fullstack`, `aws-cdk`, `github-actions` を前提とし、常時課金リソース（RDS, NAT Gateway, 常時稼働コンテナ, PoC 段階の WAF 等）を排除したサーバーレス構成を採用する。

```mermaid
flowchart TB
    subgraph Actors["アクター"]
        Arranger["手配者 (特定IP)"]
        Recipient["利用者 (SMS経由)"]
        Operator["運用者 (SSO/認証)"]
    end

    subgraph Edge["エッジ / 配信"]
        CF["Amazon CloudFront + CloudFront Functions (IP制限 / セキュリティヘッダ)"]
        S3Web["Amazon S3 (フロントエンド静的アセット)"]
    end

    subgraph Compute["API / ビジネスロジック"]
        APIGW["Amazon API Gateway (HTTP API)"]
        Lambda["AWS Lambda (TypeScript / Node.js)"]
    end

    subgraph Data["データ / ストレージ"]
        DDB["Amazon DynamoDB (オンデマンド課金)"]
        S3PDF["Amazon S3 (対象ドキュメント PDF 非公開バケット)"]
    end

    subgraph Auth["認証基盤"]
        Cognito["Amazon Cognito (本番は Entra ID と OIDC/SAML 連携)"]
    end

    subgraph Notify["通知基盤"]
        SMS["AWS End User Messaging / SNS (検証時はモック切替)"]
        SES["Amazon SES (運用者メール通知 / 検証時はモック切替)"]
    end

    Arranger --> CF
    Recipient --> CF
    Operator --> CF

    CF --> S3Web
    CF --> APIGW
    APIGW --> Lambda

    Lambda --> DDB
    Lambda --> S3PDF
    Lambda --> SMS
    Lambda --> SES
    APIGW -.->|JWT 検証| Cognito
    Operator -.->|ログイン| Cognito
```

### 1.1 クラウドコスト最小化の方針

| レイヤー | 採用サービス | コスト特性（PoC・検証環境） |
| :--- | :--- | :--- |
| フロントエンド | S3 + CloudFront | S3 無料枠・低単価、CloudFront 無料枠（月 1TB 転送まで無料） |
| IP 制限 | CloudFront Functions（または Lambda Authorizer） | リクエスト課金のみ（月額固定費ゼロ、PoC では WAF 不使用） |
| API / バックエンド | API Gateway (HTTP API) + Lambda | HTTP API は REST API より約 70% 安価、Lambda は無料枠大きく待機コストゼロ |
| データベース | DynamoDB (On-Demand) | 待機コストゼロ、ブランチ環境の大量作成・破棄にも追加固定費なし |
| 認証 | Amazon Cognito | 月間 50,000 MAU まで無料枠 |
| 通知 | SNS / End User Messaging + SES | 検証・E2E 環境はモック化し、本番のみ実送信の従量課金 |

---

## 2. サブシステム別アクセス制御と認証設計

### 2.1 A. 手配フォーム（IP アドレス制限）

- PoC では WAF を使わず、**CloudFront Functions（または API Gateway のカスタム Authorizer / リソースポリシー）** にて接続元 IP（CIDR リスト）を検証する。
- CloudFront 配下に `/arrange/*` と対応する API ルート `/api/arrange/*` を配置し、許可 IP 外からのリクエストには `403 Forbidden` を返す。
- 本番運用で高度な L7 防御（レート制限・ボット対策等）が必要になった場合は、CDK の設定フラグで AWS WAF を有効化できるよう抽象化しておく。

### 2.2 B. 同意フォーム（トークン + PDF 配信）

- **同意 URL トークン**:
  - 暗号論的乱数（256bit 相当）から生成したトークンを URL クエリまたはパスに含める。
  - DB にはトークンの SHA-256 ハッシュのみを保存し、DB 漏洩時にも未同意 URL を悪用されないようにする。
- **PDF 配信と閲覧検知**:
  - 対象ドキュメント PDF（1 つの同意につき複数可）は非公開 S3 バケットに保存し、Lambda が発行する短寿命の **S3 署名付き URL**（または API プロキシ）経由でフロントエンドの埋め込み PDF ビューア（`pdfjs-dist` 等）へ読み込ませる。
  - 対象となるすべてのドキュメントについて、ビューア上で全ページ（最終ページまで）表示・スクロールしたことをクライアント側で検知し、同意チェックボックスを有効化する。

### 2.3 C. 管理 UI / 管理 API（PoC〜本番 Entra ID SSO を見据えた認証設計）

検証環境（当面 SSO なし）と本番環境（Entra ID との SSO）でアプリケーションコードを書き換えずに済むよう、**OIDC / JWT ベースの認証境界**を設ける。

- **推奨方式: Amazon Cognito User Pool を認証ブローカーとして利用**
  - **アプリ・API 側の責務（共通）**: API Gateway の JWT Authorizer で Cognito が発行した JWT を検証するのみ。フロントエンドは OIDC（PKCE フロー）で Cognito と通信する。
  - **検証・PoC 環境**: Cognito User Pool 内のテストユーザー（メール＋パスワード）でログイン、または E2E テスト用にシードされたテストアカウントで認証。
  - **本番環境**: Cognito User Pool に **外部 IdP として Microsoft Entra ID（OIDC または SAML）** を接続。アプリ側のコード変更なしで社内 SSO に切り替え可能。

---

## 3. セキュリティ設計（OWASP Top 10 対策ポイント）

- **入力バリデーション**: フロントエンド・バックエンド双方で Zod 等のスキーマバリデーションを共有（`ts-fullstack` の強みを活用）。
- **セキュリティヘッダ**: CloudFront Response Headers Policy で `Strict-Transport-Security`, `X-Content-Type-Options: nosniff`, `Referrer-Policy`, `Content-Security-Policy` を強制。
- **最小権限 IAM**: Lambda 関数ごとに必要な DynamoDB 操作・S3 プレフィックス・SES/SNS 権限のみを CDK で付与。
- **ログ・PII 保護**: CloudWatch Logs に電話番号やメールアドレス等の個人情報を平文で出力しない（マスキングまたは ID のみ出力）。

---

## 4. 開発プロセス & CI/CD パイプライン（GitHub Actions）

### 4.1 トランクベース開発とブランチ単位検証環境

```mermaid
flowchart LR
    PR["Feature Branch / PR 作成・更新"] --> Static["静的チェック (Lint / TypeCheck / Unit Test)"]
    Static --> SecStatic["SAST (Semgrep / CodeQL) & SCA (npm audit / Trivy)"]
    SecStatic --> DeployPreview["検証環境デプロイ (CDK: pr-<番号> スタック)"]
    DeployPreview --> Dynamic["E2E テスト (Playwright) & DAST (OWASP ZAP Baseline/API Scan)"]
    Dynamic -->|全パス| Ready["Merge 可能"]
    Ready -->|main へマージ| ProdDeploy["本番環境デプロイ (CDK: prod スタック)"]
    PRClose["PR クローズ / マージ"] --> DestroyPreview["検証環境自動破棄 (cdk destroy)"]
```

### 4.2 脆弱性診断（SAST / SCA / DAST）の自動化方針

| 種別 | タイミング | ツール候補（GitHub Actions） | 目的 |
| :--- | :--- | :--- | :--- |
| **SAST** | PR 作成・更新時 | CodeQL / Semgrep | TypeScript コード・IaC（CDK）のセキュリティ欠陥検知 |
| **SCA** | PR 作成・更新時 + 定期 | `pnpm audit` / Trivy / Dependabot | 依存ライブラリの既知脆弱性（CVE）検知 |
| **E2E** | 検証環境デプロイ後 | Playwright | フォーム手配〜同意〜管理画面の一連の動作検証 |
| **DAST** | 検証環境デプロイ後 | OWASP ZAP（GitHub Actions） | 稼働中の検証環境（API / Web）に対する動的脆弱性診断 |

### 4.3 ブランチ単位デプロイ時のコスト・衝突対策

- AWS CDK のスタック名・リソース名プレフィックスに環境識別子（例: `pr-12` / `prod`）を付与し、1つの AWS アカウント（または検証用アカウント）内で複数ブランチ環境を衝突なく共存させる。
- PR クローズ時に `cdk destroy` を自動実行するワークフローを組み、検証環境の放置によるリソース残留を防ぐ。
- 検証環境では SMS / メール送信をモックモード（環境変数 `NOTIFICATION_MODE=mock`）で動かし、外部送信コストと誤送信リスクをゼロにする。

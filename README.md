# consent-hub

プラットフォームにおけるバウチャー手配と同意管理を行う PoC システム。

## ドキュメント

### 全体・共通仕様
- [全体要件定義書](docs/requirements.md)（概要・業務フロー・機能一覧・共通非機能要件・CI/CD）
- [用語集・アクター定義](docs/glossary.md)（共通用語・英語名・ステータス）
- [データモデル & DynamoDB 適合性検討](docs/data-model.md)
- [アーキテクチャ・認証・CI/CD 設計書](docs/architecture.md)
- [ADR-0001: 技術スタックおよびクラウドインフラの選定](docs/adr/0001-tech-stack.md)

### サブシステム別要件定義（コロケーション）
- [A. 手配フォーム (`ArrangerForm`)](apps/arranger-form/docs/requirements.md)
- [B. 同意フォーム (`ConsentForm`)](apps/consent-form/docs/requirements.md)
- [C. 管理 UI (`OperatorUI`)](apps/operator-ui/docs/requirements.md)
- [D. 同意管理サービス (`ConsentManagementService`)](apps/consent-service/docs/requirements.md)

## 技術スタック（予定）

- **アプリケーション**: TypeScript Fullstack
- **IaC**: AWS CDK
- **CI/CD**: GitHub Actions（トランクベース開発 / ブランチ単位検証環境 / SAST・SCA・DAST・E2E 自動化）

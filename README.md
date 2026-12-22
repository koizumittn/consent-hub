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

## 開発環境（git worktree）

Issue 単位の作業は `scripts/worktree.sh` でリポジトリ外の兄弟ディレクトリ（`../consent-hub-worktrees/issue-<N>`）に作成します。

```bash
# worktree 作成（slug 省略時は origin 設定後に gh issue view で自動生成）
scripts/worktree.sh create 12 consent-api
scripts/worktree.sh create 15 --type fix

# 一覧確認
scripts/worktree.sh list

# リモート同期・遅れ確認（非破壊）
scripts/worktree.sh sync

# worktree 削除（マージ済みローカルブランチも削除）
scripts/worktree.sh remove 12
```

作成時に以下を自動実行します（対象ファイルがなければスキップ）。
- `.env` / `.env.local` のコピー（ルートおよび `apps/*` 配下、`*.example` 除外）
- 依存パッケージのインストール（`pnpm-lock.yaml` → `pnpm install --frozen-lockfile`、`package-lock.json` → `npm ci`）

主なオプション: `--type <feat|fix|docs|chore|refactor|test>` / `--base <branch>` / `--no-fetch` / `--no-gh` / `--no-install` / `--force`（`remove` 時）

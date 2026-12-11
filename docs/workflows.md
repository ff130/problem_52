# GitHub Actions ワークフロー説明

このドキュメントでは、`.github/workflows` ディレクトリに含まれる GitHub Actions ワークフローについて説明します。

---

## 1. `claude.yml` — Claude Code（対話型アシスタント）

### 概要

Issue やプルリクエストのコメントで `@claude` をメンションすると、Claude AI がタスクを実行するワークフローです。

### トリガー条件

| イベント | 条件 |
|---|---|
| `issue_comment` (created) | コメント本文に `@claude` が含まれる場合 |
| `pull_request_review_comment` (created) | レビューコメントに `@claude` が含まれる場合 |
| `pull_request_review` (submitted) | レビュー本文に `@claude` が含まれる場合 |
| `issues` (opened / assigned) | Issue 本文またはタイトルに `@claude` が含まれる場合 |

### 主な動作

1. リポジトリをチェックアウト（`actions/checkout@v4`）
2. `anthropics/claude-code-action@v1` を実行し、コメントの指示に従って Claude がコードの修正・回答・PR 作成などを行う

### 必要なシークレット

| シークレット名 | 用途 |
|---|---|
| `CLAUDE_CODE_OAUTH_TOKEN` | Claude Code の認証トークン |

### 必要なパーミッション

| パーミッション | レベル | 用途 |
|---|---|---|
| `contents` | read | リポジトリのコードを読む |
| `pull-requests` | read | PR 情報を読む |
| `issues` | read | Issue 情報を読む |
| `id-token` | write | OIDC 認証 |
| `actions` | read | CI 結果を読む |

### カスタマイズポイント

- `prompt`: Claude に固定のプロンプトを渡したい場合に設定（省略時はコメントの内容が使用される）
- `claude_args`: 許可ツールなど Claude の動作を細かく設定する引数（例: `--allowed-tools Bash(gh pr *)`）

---

## 2. `claude-code-review.yml` — Claude Code Review（自動コードレビュー）

### 概要

プルリクエストが作成・更新されると、Claude AI が自動でコードレビューを実施するワークフローです。

### トリガー条件

以下のいずれかのイベントでプルリクエストに変更があったとき：

- `opened`（PR 作成）
- `synchronize`（新しいコミットのプッシュ）
- `ready_for_review`（ドラフトから通常 PR へ変更）
- `reopened`（クローズした PR の再オープン）

### 主な動作

1. リポジトリをチェックアウト（`actions/checkout@v4`）
2. `anthropics/claude-code-action@v1` に `code-review` プラグインを読み込み、対象 PR のコードレビューを自動実行

### 必要なシークレット

| シークレット名 | 用途 |
|---|---|
| `CLAUDE_CODE_OAUTH_TOKEN` | Claude Code の認証トークン |

### 必要なパーミッション

| パーミッション | レベル | 用途 |
|---|---|---|
| `contents` | read | リポジトリのコードを読む |
| `pull-requests` | read | PR 情報を読む |
| `issues` | read | Issue 情報を読む |
| `id-token` | write | OIDC 認証 |

### カスタマイズポイント

- `paths`（コメントアウト済み）: 特定のファイルパスが変更されたときのみ実行するよう絞り込める
- `if` 条件（コメントアウト済み）: 特定の PR 作成者（外部コントリビュータなど）にのみレビューを実行するよう制限できる

---

## 共通事項

### セットアップ要件

どちらのワークフローも動作させるためには、リポジトリの **Settings > Secrets and variables > Actions** で以下のシークレットを設定する必要があります：

- `CLAUDE_CODE_OAUTH_TOKEN`: [Claude Code](https://claude.ai/code) の OAuth トークン

### 参考リンク

- [anthropics/claude-code-action](https://github.com/anthropics/claude-code-action)
- [Claude Code Action 使用方法](https://github.com/anthropics/claude-code-action/blob/main/docs/usage.md)
- [Claude Code CLI リファレンス](https://code.claude.com/docs/en/cli-reference)

# Mac と iPad のセットアップ — v0.1.0

[会話の設計](DESIGN.md) · [機能と試験条件](FEATURES.md) · [iPad アプリ](../apps/ipad/README.md)

最初に架空の画面で往復を試す。次に Mac の交換フォルダだけを共有し、iPad で画像を送る。SMB と Taildrive は独立した試験経路。どちらを使うかは実機で往復を比べて決める。専用の HTTP サーバーや外部レビューサービスは不要。

## 1. CLI と再現デモ

Node.js 22 以上と pnpm 10 を用意する。以下はリポジトリのルートから実行する。pnpm がなければ `pnpm` を `npx --yes pnpm@10.28.2` に置き換える。

```sh
pnpm install --frozen-lockfile
pnpm test
CLI="$PWD/packages/cli/dist/index.js"
node "$CLI" --version
pnpm demo
```

`pnpm demo` は毎回新しい一時ディレクトリを作り、設計担当の文章 → UI 担当の画面 → 手書きを模した赤丸と矢印 → 修正版を投稿する。実際の CLI で原画不変、返信先、画像内容、再取得時の重複なしを検査する。成功時は `PASS` と作業先を表示する。端末で続ける場合は、ビルド後に次のように新規の保存先を指定する。既存フォルダには上書きしない。

```sh
node scripts/demo.mjs "$HOME/DesignFeedbackDemo"
node "$CLI" -C "$HOME/DesignFeedbackDemo" init --sharing
```

### シミュレータでの自動往復

macOS、Xcode、XcodeGen、iOS 26.4 Simulator ランタイムを使用する。下記はビルド済み CLI を使う。別の対応ランタイムを使うときは `xcrun simctl list runtimes` の識別子を `IOS_RUNTIME` に指定する。

```sh
scripts/demo-ipad.sh
```

専用の一時 iPad を作り、架空の会話を Debug アプリに渡す。単体試験と画面操作試験で、修正版を開いて指で描き、PencilKit の合成結果を送る。Mac にコピーして `pull` を2回行い、画素差、寸法、返信先、重複なしを検査する。成功時は `PASS · CLI → iPad Simulator → PencilKit → CLI` を表示する。試験用端末だけを終了・削除し、ログと画像は表示された一時フォルダに残す。既存のシミュレータや実機にはインストールしない。共有回線と Apple Pencil の試験は別途行う。

## 2. 対象プロジェクトと共有境界

```sh
PROJECT="/path/to/your/project"
node "$CLI" -C "$PROJECT" init --sharing
node "$CLI" -C "$PROJECT" init --sharing --yes
node "$CLI" -C "$PROJECT" init --sharing --json
```

- 初回はプレビュー。`--yes` で `.feedback/` と必要な Git 除外を作る。Git 外では投稿時に `-s checkout` のように話題名を指定する。`--agents` は必要なプロジェクトだけに追加する。既存の dfb 指示と衝突したら自動で置換しない。
- `--sharing` はローカルの Tailscale 状態、SMB 登録、ゲスト許可、Taildrive CLI 対応を調べる。`sharing.path` が共有対象、`sharing.name` が推奨共有名。`unknown` や null は未判定。表示された IP・パスを公開物に貼らない。`--yes` を付けても共有、権限、tailnet ポリシーは変更しない。
- 共有するのは **対象の `.feedback/exchange/` だけ**。非共有の `sessions/`、プロジェクト全体、ホームは選ばない。フォルダ選択画面では ⇧⌘G で表示された絶対パスを入力できる。
- Mac と iPad の Tailscale を起動し、同じ tailnet への接続を確認する。両経路を比べる際はアプリの接続先を片方ずつ登録する。同じプロジェクトを二重登録すると重複排除によって実際に使った経路が分かりにくい。

## 3A. SMB

**Mac の管理者操作**　[macOS のファイル共有](https://support.apple.com/guide/mac-help/set-up-file-sharing-on-mac-mh17131/mac)を開く。システム設定 → 一般 → 共有 → ファイル共有の詳細で、既存の共有とゲスト許可を先に確認する。意図しない既存共有を公開したままサービスを有効にしない。

1. 共有フォルダに交換先を追加し、実際の共有名を控える。本人用の登録ユーザに読み書きを許可し、不要なユーザ・全員・ゲストのアクセスを外す。管理者アカウントは他の領域にアクセスできる場合がある。共有専用アカウントを使う場合は、そのユーザで投稿配下の読み書きも確認する。CLI が作るディレクトリは所有者限定なので、必要な権限は交換先のみに継承させる。
2. オプションで SMB を有効化し、必要なアカウントを選ぶ。ファイル共有をオンにする。管理者認証やパスワードは macOS の画面で行う。TCP 445 は対象 iPad から Mac への通信に絞る。LAN 側は Tailscale の制御外なので別に確認する。ルータのポート転送は不要。
3. Mac で `/usr/sbin/sharing -l` と `init --sharing` を再確認する。登録だけでは接続や書き込みの成功を意味しない。
4. [iPad の「ファイル」](https://support.apple.com/guide/ipad/ipad8139864c/ipados)で「サーバへ接続」を選び、`smb://<Mac の Tailscale IPv4 または MagicDNS 名>` を指定。登録ユーザでログインし、共有先を開く。

## 3B. Taildrive

**tailnet 管理者の操作**　[Taildrive 公式手順](https://tailscale.com/docs/features/taildrive)の nodeAttrs で Mac に `drive:share`、iPad に `drive:access` を指定する。grants は対象の iPad から Mac に限定し、アプリ権限 `tailscale.com/cap/drive` の `shares` に実際の共有名、`access` に `rw` を指定する。既存ポリシーに統合し、他の許可で対象が広がっていないか確認する。共有用の別パスワードは不要。iPad は共有を開く側。

**Mac GUI 版**　Tailscale の Settings → File Sharing → Choose Shared Folders で交換先を追加する。初期名はフォルダ名なので、共有名をダブルクリックしてポリシーと一致させる。File Sharing が隠れている場合は配布元に合う一方だけを実行し、通信が途切れてもよいときに Tailscale を終了・再起動する。

```sh
# tailscale.com から導入した版
defaults write "$HOME/Library/Preferences/io.tailscale.ipn.macsys.plist" FileSharingConfiguration -string show
# Mac App Store 版
defaults write io.tailscale.ipn.macos FileSharingConfiguration -string show
```

**CLI 対応版**　`tailscale drive list` で同名の共有がないことを確認し、`init --sharing` が示す `tailscale drive share <共有名> <絶対パス>` を実行する。GUI 版で非対応と表示されたら設定画面を使う。

**iPad 側**　端末自身の Tailscale が提供する WebDAV の入口は `http://100.100.100.100:8080/`。tailnet の DNS 名 → Mac 名 → 共有名とたどる。このアプリは iPadOS のフォルダ選択画面で読み書きできる URL を必要とする。WebDAV をその形式で公開できるプロバイダを使う。標準「ファイル」で直接開けるとは限らない。アプリ内の直接 WebDAV 接続は未実装。プロバイダで選択できなければ、そこで未達として記録する。

## 4. 署名・インストール

iPadOS 17 以上を対象とする。Xcode に開発アカウント、署名用証明書と秘密鍵、対象端末を含む有効な開発プロファイルが必要。固有の Team ID や署名済みアプリはリポジトリに含めない。

```sh
DEVELOPMENT_TEAM="<Team ID>" scripts/build-ipad.sh
APP="$PWD/apps/ipad/DerivedData/Build/Products/Release-iphoneos/DesignFeedback.app"
codesign --verify --deep --strict "$APP"
xcrun devicectl list devices
xcrun devicectl device install app --device "<対象 iPad の識別子>" "$APP"
```

ビルドは Xcode の自動署名と既存プロファイルを使う。署名に失敗したら `apps/ipad` で `xcodegen generate` 後、Xcode の Signing & Capabilities でチーム、Bundle ID、端末登録を確認する。永続設定は `project.yml` 側に反映する。接続時は iPad をロック解除し、必要ならコンピュータの信頼とデベロッパモードを有効にする。インストールは実機を接続してから行う。

## 5. 本人とエージェントの一往復

1. アプリのフォルダボタンから交換ルートを選ぶ。投稿ごとのサブフォルダを選ばない。起動・復帰・前面30秒ごと・手動更新で会話が集まる。
2. エージェントは次のように発言し、作業を続ける。画像は指定したものだけを投稿する。`--author` は共有用の表示名。入力 PNG の相対パスはコマンドを実行した場所が基準。

```sh
node "$CLI" -C "$PROJECT" push -s checkout --author UI担当 -m "合計欄を移動しました" 1-home.png
node "$CLI" -C "$PROJECT" pull --json
node "$CLI" -C "$PROJECT" pull --context 20 --json
```

3. 本人は画面を開き、Apple Pencil で丸や矢印を描き「画像を送る」。文字や音声は任意。返信は元の投稿の `messages/<uuid>/` に残る。
4. エージェントは再開時に `issues` と `new_replies` を確認し、`conversations[0].timeline` の `reply_to`、`images[].path` から原画と描線を比較する。パスはプロジェクトの `.feedback/` 基準。以前の版と現版を照合し、必要なら修正して続きを投稿する。取り込み済み ID と処理済み ID は別に管理する。承認や完了操作は不要。

## 6. 切り分け

| 症状 | 確認する順序 |
|---|---|
| SMB が開けない | Tailscale 接続 → TCP 445 → ファイル共有のオン・オフ → 登録ユーザ → 交換先と下位フォルダの権限 |
| Taildrive が空、接続リセット、403 | 接続状態 → 端末属性 → 共有名と grants → WebDAV プロバイダ。Mac 自身の入口を開く試験と iPad からの試験は分ける |
| 「ファイル」には見えるがアプリに出ない | フォルダ選択可否 → ルート直下のセッション → 投稿の round.json と PNG → 接続先再登録 |
| 保存できない | 共有の書き込み・一時ファイル改名・再読込を確認。編集中は閉じず再接続。未送信の描画はアプリ終了後に復元できない |
| Mac に届かない | プロバイダの同期 → 投稿先と UUID → message.json と添付 → pull の issues。終了値2なら同期完了後に再試行。再 pull の新着0件は正常 |

両経路とも[実機試験表](FEATURES.md)に、収集 → 表示 → 描画 → 同じフォルダへの保存 → Mac 側の検知を記録する。各3往復と切断復帰1回を行い、Apple Pencil の追従、遅延、パームリジェクション、筆圧、消去、undo、保存、音声、許可外端末からの拒否を確認する。

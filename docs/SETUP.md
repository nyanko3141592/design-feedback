# Mac と iPad のセットアップ — v0.6.0

[会話の設計](DESIGN.md) · [機能と試験条件](FEATURES.md) · [iPad アプリ](../apps/ipad/README.md)

会話の正本は Mac のフォルダに置く。iPad は Tailscale Serve 経由で画像を取得し、返信を追加する。デモを使う場合は手順1から、既存プロジェクトなら手順2で対象を指定する。SMB と Taildrive の設定は不要。

## 1. CLI と再現デモ

Node.js 22 以上と pnpm 10 を用意する。サーバーのビルドと全件テストには Go 1.25 以上も必要。以下はリポジトリのルートから実行する。pnpm がなければ `pnpm` を `npx --yes pnpm@10.28.2` に置き換える。

```sh
pnpm install --frozen-lockfile
pnpm test
CLI="$PWD/packages/cli/dist/index.js"
node "$CLI" --help
pnpm demo
```

`pnpm demo` は毎回新しい一時ディレクトリを作り、設計担当の文章 → UI 担当の画面 → 手書きを模した赤丸と矢印 → 修正版を投稿する。実際の CLI で原画不変、返信先、画像内容、再取得時の重複なしを検査する。成功時は `PASS` と作業先を表示する。端末で続ける場合は、ビルド後に次のように新規の保存先を指定する。既存フォルダには上書きしない。

```sh
node scripts/demo.mjs "$HOME/DesignFeedbackDemo"
PROJECT="$HOME/DesignFeedbackDemo"
```

### macOS でのメモリ計測

`pnpm test` の後で `python3 scripts/bench-sync.py` を実行する。ベンチマークは一時フォルダと loopback の空きポートを使い、実際の交換先や Serve 設定を変更しない。1206×2622 の疑似乱数 PNG を GET・POST し、`ps` でサーバー単体の RSS をサンプリングする。続いて 256×256 の PNG 付き投稿を1,000件複製し、`/usr/bin/time -l` で `pull --json` の初回と再実行5回の中央値を計測する。出力は秒と MiB。v0.2.0 と比較するときは旧版を別フォルダに展開し、依存導入・ビルド後にそこから `python3 /path/to/v0.4.0/scripts/bench-sync.py node apps/server/server.mjs` を実行する。

### シミュレータでの自動往復

macOS、Xcode、XcodeGen、iOS 26.4 Simulator ランタイムを使用する。下記はビルド済み CLI を使う。別の対応ランタイムを使うときは `xcrun simctl list runtimes` の識別子を `IOS_RUNTIME` に指定する。

```sh
scripts/demo-ipad.sh
```

専用の一時 iPad を作り、架空の会話を Debug アプリに渡す。Design Feedback Demo と Fieldnotes を切り替え、main と feature/compact の投稿を比較し、後者に返信する。操作ごとのスクリーンショットをテスト結果から書き出し、保存先を Screenshots 行に出力する。続いてデモのボード上の2枚の下に別々の線を描いてまとめて送り、会話の単一画像でも送信する。pull 後に2枚の個別返信と全体図、単一画像への返信を確認する。グリッドの表示切替と書き出し時の白地、描画前後の全体表示ボタンの位置、時系列の開閉も検査する。既定は一時的な localhost API 経由。代替のフォルダ経由は `DF_DEMO_MODE=folder scripts/demo-ipad.sh` で試せる。Mac で `pull` を2回行い、画素差、寸法、返信先、重複なしを検査する。成功時は `PASS · CLI → iPad Simulator → PencilKit → CLI` を表示する。試験用端末だけを終了・削除し、ログと画像は表示された一時フォルダに残す。既存のシミュレータや実機にはインストールしない。実機の Apple Pencil 操作は手順5で行う。

## 2. 対象プロジェクトと共有境界

```sh
# デモの場合は手順1の PROJECT をそのまま使う
PROJECT="/path/to/your/project"
node "$CLI" -C "$PROJECT" init
node "$CLI" -C "$PROJECT" init --yes
```

- 初回はプレビュー。`--yes` で `.feedback/` と必要な Git 除外を作る。Git 外では投稿時に `-s checkout` のように話題名を指定する。`--agents` は必要なプロジェクトだけに追加する。既存の dfb 指示と衝突したら自動で置換しない。
- 代替経路用の `init --sharing` はローカルの Tailscale 状態、SMB 登録、ゲスト許可、Taildrive CLI 対応を調べる。`sharing.path` が共有対象、`sharing.name` が推奨共有名。`unknown` や null は未判定。表示された IP・パスを公開物に貼らない。`--yes` を付けても共有、権限、tailnet ポリシーは変更しない。
- 共有するのは **対象の `.feedback/exchange/` だけ**。非共有の `sessions/`、プロジェクト全体、ホームは選ばない。フォルダ選択画面では ⇧⌘G で表示された絶対パスを入力できる。
- Mac と iPad の Tailscale を起動し、同じ tailnet への接続を確認する。標準経路では MagicDNS を使用する。

## 3. Mac の同期 API と Tailscale Serve

同じ Mac ユーザで実行する。Go 1.25 以上、Node.js、Python 3、Tailscale CLI が必要。`tailscale serve status --json` で既存サービスを確認し、8787 番が別用途なら上書きしない。API 独自の認証はないため、tailnet の許可を信頼できる端末から Mac の TCP 8787 に絞る。ローカルの他プロセスも API を利用できる。

```sh
scripts/install-server.sh "$PROJECT/.feedback/exchange"
launchctl print "gui/$(id -u)/org.design-feedback.sync"
curl --noproxy '*' -fsS http://127.0.0.1:47831/v1/timeline
tailscale serve status --json
tailscale serve --bg --http=8787 http://127.0.0.1:47831
HOST=$(tailscale status --json | node -pe 'JSON.parse(require("fs").readFileSync(0)).Self.DNSName.slice(0,-1)')
curl --noproxy '*' -fsS "http://$HOST:8787/v1/timeline"
tailscale serve status --json
```

[Serve の --bg](https://tailscale.com/docs/reference/tailscale-cli/serve) で端末・Tailscale 再起動後も設定を維持する。8787 の HTTP 転送先が上記 loopback で、Foreground や AllowFunnel に対象設定がないことを確認する。Funnel は有効化しない。HTTP は tailnet の WireGuard 経由で使い、HTTPS 証明書は不要。

**更新と復帰**　スクリプトは Go 標準ライブラリだけで同期 API をビルドし、単体バイナリを `~/Library/Application Support/DesignFeedback/` にコピーし、ユーザの LaunchAgent を登録する。起動はログイン後で、プロセス終了時は KeepAlive が再起動する。開発ボリュームの再マウントは不要。VM 移動時はホーム、交換先の絶対パス、Tailscale の端末状態を維持する。移動後は上記の状態表示と2つの GET を再確認する。更新やパス変更時はインストールを再実行する。単一フォルダ指定で再実行すると複数登録からその1件に切り替わる。端末を作り直した場合は Serve を再設定し、アプリの URL も合わせる。

**デモ専用の疎通試験**　手順1のデモを配信している場合のみ `node scripts/check-sync.mjs "$HOME/DesignFeedbackDemo" "http://$HOST:8787"` を実行する。投稿と赤丸付きの返信を1件ずつ追加し、同じ返信の再送と pull 2回で新着が1件、0件となることを確認する。デモの未取込返信も取り込むため、本人の送信前に行う。

**停止**　この用途の転送だけを `tailscale serve --http=8787 off` で解除し、`launchctl bootout "gui/$(id -u)/org.design-feedback.sync"` を実行する。次のログインからも停止するには `~/Library/LaunchAgents/org.design-feedback.sync.plist` を退避する。会話データはそのまま残る。

### 複数プロジェクトを登録する

各プロジェクトで `init --yes` を済ませる。初期表示名はフォルダ名で、初期化時に `--name` を指定できる。次の例にならい `~/Library/Application Support/DesignFeedback/projects.json` に登録する。`root` はプロジェクトルートの絶対パス。`name` は任意の表示名で、元の投稿ファイルは書き換えない。設定は Mac 内だけに置く。

```json
{
  "projects": [
    { "root": "/absolute/path/to/DesignFeedbackDemo" },
    { "root": "/absolute/path/to/DesignFeedbackStudio", "name": "Fieldnotes" }
  ]
}
```

```sh
cfg="$HOME/Library/Application Support/DesignFeedback/projects.json"
scripts/install-server.sh "$cfg"
curl --noproxy '*' -fsS http://127.0.0.1:47831/v1/projects
```

設定変更後は同じコマンドで再登録する。交換先が存在しない場合や ID の重複は、既存サービスを停止する前に検出する。移行時は従来の交換先を先頭にする。すべての登録先で Serve のアクセス範囲を共有するため、接続端末に見せてよいプロジェクトだけを登録する。新規投稿のブランチ名も共有情報になる。

iPad の「会話」でプロジェクト見出しの下の行を選ぶと、直接ボードが開く。左上のボタンで一覧をたためる。「新着」はこの端末でまだ開いていない返信がある印。時系列は右端から指で左に引くか、上部の吹き出しを押して確認する。右パネルの上部を右に払うか、閉じるボタンを押すと描きかけのマップに戻れる。投稿に矢印を添える場合は [線図の指定例](DESIGN.md#任意の線図) を参照。

新しい会話はプロジェクト見出しの作成ボタンからタイトルを入力する。Mac でそのプロジェクトの `design-feedback pull --json` を実行し、`thread_requests` の `target` を使って `design-feedback push -s <target> -m "最初の案です" 1-home.png` を実行する。タイトルは表示用の入力として扱う。投稿するブランチを先に確認する。再読み込みすると同じ行のボードに画像が届く。旧サーバーでは閲覧・返信を継続できる。作成で HTTP 404 が出たら現行の `scripts/install-server.sh` で更新する。フォルダ接続で空のプロジェクトを使う場合は、まず Mac から投稿して識別情報を共有する。

### 代替 A　SMB

代替接続ではアプリの歯車 → フォルダ → 交換フォルダを追加で、セッションの親である交換先を選択する。以下の A・B は標準接続なら飛ばす。

**Mac の管理者操作**　[macOS のファイル共有](https://support.apple.com/guide/mac-help/set-up-file-sharing-on-mac-mh17131/mac)を開く。システム設定 → 一般 → 共有 → ファイル共有の詳細で、既存の共有とゲスト許可を先に確認する。意図しない既存共有を公開したままサービスを有効にしない。

1. 共有フォルダに交換先を追加し、実際の共有名を控える。本人用の登録ユーザに読み書きを許可し、不要なユーザ・全員・ゲストのアクセスを外す。管理者アカウントは他の領域にアクセスできる場合がある。共有専用アカウントを使う場合は、そのユーザで投稿配下の読み書きも確認する。CLI が作るディレクトリは所有者限定なので、必要な権限は交換先のみに継承させる。
2. オプションで SMB を有効化し、必要なアカウントを選ぶ。ファイル共有をオンにする。管理者認証やパスワードは macOS の画面で行う。TCP 445 は対象 iPad から Mac への通信に絞る。LAN 側は Tailscale の制御外なので別に確認する。ルータのポート転送は不要。
3. Mac で `/usr/sbin/sharing -l` と `init --sharing` を再確認する。登録だけでは接続や書き込みの成功を意味しない。
4. [iPad の「ファイル」](https://support.apple.com/guide/ipad/ipad8139864c/ipados)で「サーバへ接続」を選び、`smb://<Mac の Tailscale IPv4 または MagicDNS 名>` を指定。登録ユーザでログインし、共有先を開く。

### 代替 B　Taildrive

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
DF_SERVER_HOST="$HOST" DEVELOPMENT_TEAM="<Team ID>" scripts/build-ipad.sh
APP="$PWD/apps/ipad/DerivedData/Build/Products/Release-iphoneos/DesignFeedback.app"
codesign --verify --deep --strict "$APP"
xcrun devicectl list devices
xcrun devicectl device install app --device "<対象 iPad の識別子>" "$APP"
xcrun devicectl device process launch --device "<対象 iPad の識別子>" com.nyanko3141592.DesignFeedback
```

`DF_SERVER_HOST` はポート・末尾のドットを除いた完全な MagicDNS 名。省略時はビルドする Mac から自動取得する。ビルドは Xcode の自動署名と既存プロファイルを使う。署名に失敗したら `apps/ipad` で `xcodegen generate` 後、Xcode の Signing & Capabilities でチーム、Bundle ID、端末登録を確認する。永続設定は `project.yml` 側に反映する。接続時は iPad をロック解除し、必要ならコンピュータの信頼とデベロッパモードを有効にする。インストールは実機を接続してから行う。

## 5. 本人とエージェントの一往復

1. アプリを起動する。歯車 → 接続設定で Tailscale Serve と `http://<Mac>.<tailnet>.ts.net:8787` を確認する。変更後は「接続」を押す。起動・復帰・前面30秒ごと・手動更新で会話が集まる。
2. エージェントは次のように発言し、作業を続ける。画像は指定したものだけを投稿する。`--author` は共有用の表示名。入力 PNG の相対パスはコマンドを実行した場所が基準。

```sh
node "$CLI" -C "$PROJECT" push -s checkout --author UI担当 -m "合計欄を移動しました" 1-home.png
node "$CLI" -C "$PROJECT" pull --json
node "$CLI" -C "$PROJECT" pull --context 20 --json
```

3. 本人は「ボード」で Apple Pencil を使い、画像上や周囲の余白に描く。指で移動、2本指で拡大縮小。「2 枚を送る」など枚数を確認して送る。「会話」は文脈の確認、原寸での手書き、文字や音声の追加に使う。返信は元の投稿の `messages/<uuid>/` に残る。
4. エージェントは再開時に `issues` と `new_replies` を確認し、`conversations[0].timeline` の `reply_to`、`images[].path` から原画と描線を比較する。パスはプロジェクトの `.feedback/` 基準。以前の版と現版を照合し、必要なら修正して続きを投稿する。取り込み済み ID と処理済み ID は別に管理する。承認や完了操作は不要。

## 6. 切り分け

| 症状 | 確認する順序 |
|---|---|
| 会話が開けない | localhost の GET → `~/Library/Logs/DesignFeedback/sync.err` → Serve の状態 → 完全な MagicDNS 名とポート → 両端の接続と権限 → `sync.log` の HTTP 状態 |
| 返信に失敗 | マップ送信中に切れた場合は同じ会話で「不足分を再送」。Macは回を限定せず pull する。単一画像の編集では画面を保持して再接続。409 は投稿や返信の競合なので別内容で上書きしない。添付サイズと形式は [API 契約](../apps/server/README.md) を確認 |
| SMB が開けない | Tailscale 接続 → TCP 445 → ファイル共有のオン・オフ → 登録ユーザ → 交換先と下位フォルダの権限 |
| Taildrive が空、接続リセット、403 | 接続状態 → 端末属性 → 共有名と grants → WebDAV プロバイダ。Mac 自身の入口を開く試験と iPad からの試験は分ける |
| 「ファイル」には見えるがアプリに出ない | フォルダ選択可否 → ルート直下のセッション → 投稿の round.json と PNG → 接続先再登録 |
| 保存できない | 共有の書き込み・一時ファイル改名・再読込を確認。編集中は閉じず再接続。未送信の描画はアプリ終了後に復元できない |
| Mac に届かない | API の reply 201/200 またはプロバイダの同期 → 投稿先と UUID → message.json と添付 → pull の issues。終了値2なら同期完了後に再試行。再 pull の新着0件は正常 |

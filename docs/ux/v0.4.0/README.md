# プロジェクト切替と返信の検収

iPad Air 11 インチのシミュレータで、CLI が生成した2つの架空プロジェクトを表示した。画像を選ぶと等倍で開ける。`scripts/demo-ipad.sh` で同じ手順を再現できる。

| 1　プロジェクト一覧 | 2　Design Feedback Demo | 3　Fieldnotes に切替 |
|---|---|---|
| [![一覧](01-projects.png)](01-projects.png) | [![購入画面](02-demo.png)](02-demo.png) | [![旅程の詳細](03-branches.png)](03-branches.png) |
| 4　投稿カード | 5　右の案に書き込み | 6　送信後の会話 |
| [![ブランチ別の投稿](04-posts.png)](04-posts.png) | [![余白に描いたチェック](05-ink.png)](05-ink.png) | [![元の投稿と画像返信](06-reply.png)](06-reply.png) |

Fieldnotes は左が `main`、右が `feature/compact`。どちらも r001 だが、右の画像の余白に描いたチェックは `feature/compact` の投稿にだけ届く。検証スクリプトは両プロジェクトで `pull --json` を実行し、返信先 ID、ブランチ、件数を検査する。

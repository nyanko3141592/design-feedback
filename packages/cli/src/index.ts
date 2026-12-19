#!/usr/bin/env node
import { Command } from "commander";
import { setTimeout as delay } from "node:timers/promises";
import {
  init,
  session,
  projectRoot,
  push,
  conversation,
  manifest,
  inspect,
  close,
  check,
} from "@design-feedback/core";

const app = new Command()
  .configureHelp({ showGlobalOptions: true })
  .helpOption("-h, --help", "使い方を表示")
  .helpCommand("help [command]", "コマンドの使い方を表示")
  .name("design-feedback")
  .version("0.1.0")
  .description(
    "画面を投稿して、手書きで会話する。返信を待たずに作業を続けられます。",
  )
  .option(
    "-C, --project <path>",
    "対象プロジェクトのルート（既定は現在地）",
    ".",
  )
  .option("-s, --session <name>", "会話名（Git 外では必須）")
  .option("--json", "結果を JSON で出力")
  .showHelpAfterError("design-feedback --help で使い方を確認できます。")
  .addHelpText(
    "after",
    `
はじめて使うとき
  design-feedback init                  変更予定を確認
  design-feedback init --yes            初期化
  design-feedback push 1-home.png -t 一覧 -m 余白を確認
  design-feedback pull --json           返信の確認・再取得

共有するのは .feedback/exchange/ だけです。
各操作の詳細は design-feedback <command> --help を参照してください。`,
  );
const options = () =>
  app.opts<{ project: string; session?: string; json?: boolean }>();
const root = () => projectRoot(options().project);
const context = (create = false) => session(root(), options().session, create);
function print(value: unknown, message: string) {
  console.log(options().json ? JSON.stringify(value) : message);
}
const append = (s: string, v: string[] = []) => [...v, s];
app
  .command("init")
  .description("導入予定を表示。--yes で適用")
  .option("--yes", "表示された構成を作成")
  .option("--name <name>", "プロジェクト表示名")
  .option("--agents", "AGENTS.md にローカルレビュー手順を追記")
  .action((opts) => {
    const info = init(root(), opts);
    print(
      info,
      [
        info.root,
        info.changes.length
          ? (info.applied ? "初期化しました: " : "変更予定: ") +
            info.changes.join(", ")
          : "初期化済みです。変更はありません。",
        info.changes.length && !info.applied
          ? "同じコマンドに --yes を付けて適用してください。"
          : "共有先: .feedback/exchange/",
      ].join("\n"),
    );
  });
app
  .command("push")
  .option("--markers", "任意の意思表示用テンプレートを追加")
  .description("番号付き PNG を投稿（外部送信なし）")
  .argument("[png...]", "例: 1-home.png 2-detail.png")
  .option("-t, --title <title>", "一覧のタイトル")
  .option("-m, --message <text>", "本人に確認してほしい点")
  .option("-c, --caption <file=text>", "画像ごとの説明（繰り返し可）", append)
  .option("--drop <name>", "前回から外すファイル名（繰り返し可）", append)
  .option("--expect <name>", "必須のファイル名（繰り返し可）", append)
  .option(
    "--capture <executable>",
    "信頼する撮影プログラム。出力先は環境変数 DESIGN_FEEDBACK_OUTPUT",
  )
  .action(async (files, opts) => {
    const result = await push(context(true), files, opts);
    print(
      result,
      result.notice +
        "\n" +
        result.path +
        "\n確認後は design-feedback pull で回収できます。",
    );
  });
type Result = Awaited<ReturnType<typeof inspect>>;
function report(rounds: Result[], s: ReturnType<typeof context>) {
  const thread = conversation(s, rounds);
  const latest = rounds.at(-1)!;
  const lines = rounds.flatMap((reply, n) => {
    const post = thread.turns[n]!;
    const label = { unseen: "未見", seen: "見た", feedback: "FBあり" }[
      reply.state
    ];
    return [
      reply.project +
        " / " +
        reply.session +
        " / " +
        reply.round +
        " · " +
        label +
        (reply.fresh ? "（新着）" : "") +
        " · 未処理 " +
        reply.pending +
        (reply.closed ? " · 終了済み" : ""),
      post.title + " — " + post.message,
      "対象版: " + reply.revision,
      ...reply.screens.flatMap((i) => [
        i.id + "  " + i.original,
        ...(i.annotated ? ["  → " + i.annotated] : []),
        ...i.comments.map((c) => "  コメント: " + c),
        ...i.audio.map((a) => "  音声: " + a),
      ]),
      ...reply.warnings.map((w) => "確認: " + w),
      ...(reply.reply_id
        ? [
            "返信: " +
              reply.reply_id +
              " · " +
              reply.source +
              (reply.decision ? " · " + reply.decision : ""),
          ]
        : []),
    ];
  });
  print(
    {
      conversation: thread,
      ...latest,
      rounds,
      new_replies: rounds.filter((r) => r.fresh).map((r) => r.reply_id),
    },
    lines.join("\n"),
  );
  if (rounds.some((r) => r.error)) process.exitCode = 2;
}
for (const [name, description] of [
  ["status", "投稿の未見・既読・返信を確認（取り込みなし）"],
  ["pull", "過去の投稿を含め、会話と手書き返信を取得"],
  ["wait", "任意で新しいフィードバックだけを待つ"],
  ["approve", "任意の承認メモを記録（次の提示には不要）"],
] as const) {
  const cmd = app.command(name).description(description);
  if (name === "approve")
    cmd
      .requiredOption("--round <id>", "本人が承認した現在の回")
      .requiredOption("--source <text>", "本人の承認を確認した出典");
  else cmd.option("--round <id>", "投稿を指定（既定は会話全体）");
  if (name === "pull")
    cmd.option("--done <source>", "本人から受けた修正依頼の出典。--round 必須");
  if (name === "wait")
    cmd.option("--timeout <seconds>", "待機上限。時間切れは終了値 3", "300");
  if (name === "pull" || name === "wait")
    cmd.option(
      "--trust-marker",
      "本人専用の共有で approved.txt を承認として扱う",
    );
  cmd.action(async (opts) => {
    const s = context();
    if (name === "status" && !s.ids.length) {
      print(
        { session: s.id, closed: s.closed, round: null, rounds: [] },
        "画像はまだ提示されていません。",
      );
      return;
    }
    check(
      s.ids.length,
      "まだ提示された画像がありません。まず push してください。",
    );
    const manual =
      name === "approve" || opts.done !== undefined
        ? {
            decision:
              name === "approve"
                ? ("approved" as const)
                : ("changes_requested" as const),
            source: opts.source ?? opts.done,
            round: opts.round,
          }
        : undefined;
    if (manual) check(opts.round, "--round で対象の回を指定してください。");
    const timeout = Number(opts.timeout ?? 0);
    check(
      Number.isFinite(timeout) && timeout >= 0,
      "--timeout は0以上の秒数で指定してください。",
    );
    const deadline = Date.now() + timeout * 1000;
    while (true) {
      const active = context();
      check(
        active.id === s.id,
        "待機中にブランチが変わりました。対象を確認してください。",
      );
      const results: Result[] = [];
      for (const id of opts.round ? [opts.round] : active.ids) {
        const m = manifest(active, id);
        results.push(
          await inspect(active, m, {
            record: name !== "status",
            manual,
            trustMarker: opts.trustMarker,
          }),
        );
      }
      if (
        name !== "wait" ||
        active.closed ||
        results.some((r) => r.error || (r.fresh && r.state === "feedback"))
      ) {
        report(results, active);
        return;
      }
      if (Date.now() >= deadline) {
        report(results, active);
        process.exitCode = 3;
        return;
      }
      await delay(Math.min(1000, deadline - Date.now()));
    }
  });
}
app
  .command("close")
  .description("会話を終了。履歴は保持し、承認はしない")
  .requiredOption("--yes", "終了を確認")
  .action(() => {
    const result = close(context());
    print(
      result,
      result.session + " を終了しました。ファイルと承認履歴は保持しています。",
    );
  });
app.parseAsync().catch((error) => {
  const code = (error as NodeJS.ErrnoException).code;
  const path = (error as NodeJS.ErrnoException).path;
  const message =
    code === "ENOENT"
      ? "ファイルまたはフォルダが見つかりません: " + path
      : code === "EACCES"
        ? "読み書きの権限を確認してください: " + path
        : error instanceof Error
          ? error.message
          : String(error);
  if (options().json) console.log(JSON.stringify({ error: message }));
  else console.error("design-feedback: " + message);
  process.exitCode = 1;
});

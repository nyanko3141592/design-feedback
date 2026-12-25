#!/usr/bin/env node
import { openings } from "./threads.js";
import { sharing } from "./sharing.js";
import { Command, Option } from "commander";
import { setTimeout as delay } from "node:timers/promises";
import {
  init,
  session,
  sessions,
  projectRoot,
  push,
  conversation,
  projectHistory,
  manifest,
  inspect,
  pullRounds,
  settleMaps,
  close,
  check,
} from "@design-feedback/core";

const app = new Command()
  .configureHelp({ showGlobalOptions: true })
  .helpOption("-h, --help", "使い方を表示")
  .helpCommand("help [command]", "コマンドの使い方を表示")
  .name("design-feedback")
  .version("0.6.0")
  .description(
    "会話に入り込んで、画像でフィードバックする。投稿後も作業を続けられます。",
  )
  .option(
    "-C, --project <path>",
    "対象プロジェクトのルート（既定は現在地）",
    ".",
  )
  .option(
    "-s, --session <name>",
    "話題名（pull で省略するとプロジェクト全体を検索）",
  )
  .option("--json", "結果を JSON で出力")
  .showHelpAfterError("design-feedback --help で使い方を確認できます。")
  .addHelpText(
    "after",
    `
はじめて使うとき
  design-feedback init                  変更予定を確認
  design-feedback init --yes --sharing  初期化して共有方法を表示
  design-feedback push -s icons --format assets.json  番号なしの画像を投稿
  design-feedback push 1-home.png --author UI担当 -m 余白を広げました
  design-feedback push -m 位置を調整中です
  design-feedback pull --json           会話と新しい返信を読む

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
  .option("--sharing", "SMB と Taildrive の設定状況を調べ、接続手順を表示")
  .option("--agents", "AGENTS.md に投稿と返信の手順を追記")
  .action((opts) => {
    const info = init(root(), opts);
    const guide = opts.sharing ? sharing(info.root) : undefined;
    print(
      { ...info, sharing: guide },
      [
        info.root,
        info.changes.length
          ? (info.applied ? "初期化しました: " : "変更予定: ") +
            info.changes.join(", ")
          : "初期化済みです。変更はありません。",
        info.changes.length && !info.applied
          ? "同じコマンドに --yes を付けて適用してください。"
          : "共有先: .feedback/exchange/",
        ...(guide?.steps ?? []),
      ].join("\n"),
    );
  });
app
  .command("push")
  .addOption(
    new Option("--markers", "任意の意思表示用テンプレートを追加").hideHelp(),
  )
  .description("会話に画像や文章を投稿。文章のみなら -m を指定")
  .argument("[png...]", "例: 1-home.png 2-detail.png")
  .addHelpText(
    "after",
    `
番号のない PNG を送る
  画像と同じフォルダに assets.json を保存します。
  {"images":[{"id":"a","name":"青.png"},{"id":"b","name":"橙.png"}]}
  design-feedback push -s icons --format assets.json

この回に並べる画像をすべて指定します。以前の回の画像は履歴に残ります。
Git 管理外では -s で話題を指定してください。`,
  )
  .option(
    "--format <file>",
    "画像IDとファイル名を含む投稿JSON。候補セット・線図も指定可能",
  )
  .option("--author <name>", "会話に表示するエージェント名（共有先にも表示）")
  .option("-t, --title <title>", "話題の見出し")
  .option("-m, --message <text>", "投稿に添えるメッセージ")
  .option("-c, --caption <file=text>", "画像ごとの説明（繰り返し可）", append)
  .option(
    "--diagram <file>",
    "この投稿の画像を結ぶ線図 JSON（from, to, label）",
  )
  .option("--drop <name>", "前回から外すファイル名（繰り返し可）", append)
  .option("--expect <name>", "必須のファイル名（繰り返し可）", append)
  .option(
    "--capture <executable>",
    "信頼する画像出力プログラム。出力先は環境変数 DESIGN_FEEDBACK_OUTPUT",
  )
  .action(async (files, opts) => {
    const result = await push(context(true), files, opts);
    print(
      result,
      result.notice +
        "\n" +
        result.path +
        "\n作業を続けられます。会話の続きは design-feedback pull で読めます。",
    );
  });
type Result = Awaited<ReturnType<typeof inspect>>;
function describe(
  rounds: Result[],
  s: ReturnType<typeof context>,
  showStatus = false,
) {
  const thread = { ...conversation(s, rounds), project_id: s.projectId };
  const lines = new Map<string, string>();
  if (!options().json)
    thread.turns.forEach((post, n) => {
      const r = rounds[n]!;
      for (const reply of post.replies) {
        const map = reply.map;
        const overview = map?.kind === "overview";
        if (reply.id)
          lines.set(
            reply.id,
            [
              (reply.screens.some((i) => i.annotated)
                ? "あなた · 画像メッセージ → "
                : "あなた → ") +
                s.target +
                " / " +
                post.round +
                "「" +
                post.message +
                "」 · " +
                reply.id,
              ...(map
                ? [
                    "    送信 " +
                      map.id +
                      " · " +
                      (overview
                        ? "全体図 1枚・個別 " + (map.total - 1) + "枚"
                        : "個別") +
                      " · " +
                      [...(map.versions ?? map.targets), ...map.groups].join(
                        ", ",
                      ),
                  ]
                : []),
              ...reply.screens.flatMap((i) => [
                ...(i.annotated
                  ? [
                      "    " +
                        (overview ? "全体図" : "手書き " + i.id) +
                        " → " +
                        i.annotated,
                    ]
                  : []),
                ...(overview
                  ? []
                  : i.comments.map((text) => "    " + i.id + " · " + text)),
                ...i.audio.map((path) => "    音声 " + i.id + " → " + path),
              ]),
            ].join("\n"),
          );
      }
      lines.set(
        post.session + "/" + post.round,
        [
          post.author +
            " · " +
            s.target +
            " / " +
            post.round +
            " · " +
            post.title +
            " — " +
            post.message,
          "対象版: " + post.branch + " · " + post.revision,
          ...post.images.map(
            (i) =>
              "  " +
              i.caption +
              (i.revision_number ? " v" + i.revision_number : "") +
              " · " +
              i.original,
          ),
          ...(showStatus
            ? [{ unseen: "未見", seen: "見た", feedback: "返信あり" }[r.state]]
            : []),
          ...(r.pending ? ["  未取込 " + r.pending] : []),
          ...(r.decision ? ["  メモ " + r.decision] : []),
          ...r.warnings.map((w) => "  確認: " + w),
        ].join("\n"),
      );
    });
  const fresh = rounds.flatMap((r) => r.new_ids ?? []);
  if (rounds.some((r) => r.error)) process.exitCode = 2;
  return {
    thread,
    rounds,
    fresh,
    lines,
  };
}
type Report = ReturnType<typeof describe>;
function report(
  all: Report[],
  limit?: number,
  requests: ReturnType<typeof openings> = [],
) {
  const required = new Set(
    all.flatMap((o) =>
      o.rounds
        .filter((r) => r.new_ids?.length || r.error || r.pending)
        .map((r) => r.session + "/" + r.round),
    ),
  );
  const { turns, timeline, omitted_turns } = projectHistory(
    all.map((o) => o.thread),
    required,
    limit,
  );
  const project = all[0]?.thread;
  const conversations =
    project && turns.length
      ? [
          {
            project: project.project,
            project_id: project.project_id,
            turns,
            timeline,
            omitted_turns,
          },
        ]
      : [];
  const only = all.length === 1 ? all[0] : undefined;
  const issues = all.flatMap((o) =>
    o.rounds
      .filter((r) => r.error || r.pending)
      .map((r) => ({
        session: r.session,
        round: r.round,
        error: r.error,
        pending: r.pending,
      })),
  );
  const lines = new Map(all.flatMap((o) => [...o.lines]));
  const visible =
    !options().json && (only || conversations.length || issues.length)
      ? timeline.map(
          (t) =>
            t.created +
            " · " +
            lines.get(t.reply_id ?? t.session + "/" + t.round),
        )
      : [];
  const fresh = all.flatMap((o) => o.fresh);
  print(
    {
      conversations,
      ...(requests.length ? { thread_requests: requests } : {}),
      new_replies: fresh,
      issues,
      omitted_turns,
      ...(only && limit === undefined
        ? {
            conversation: only.thread,
            ...only.rounds.at(-1),
            rounds: only.rounds,
          }
        : {}),
    },
    [
      ...requests.map(
        (o) =>
          "新しい会話「" +
          o.title +
          "」 · design-feedback push -s " +
          o.target +
          ' -m "…"',
      ),
      visible.length
        ? [
            project!.project +
              " · 新着返信 " +
              fresh.length +
              (omitted_turns ? " · 省略した投稿 " + omitted_turns : ""),
            ...visible,
          ].join("\n\n")
        : requests.length
          ? ""
          : "まだ発言がありません。",
    ]
      .filter(Boolean)
      .join("\n"),
  );
}
for (const [name, description] of [
  ["status", "投稿の未見・既読・返信を確認（取り込みなし）"],
  ["pull", "会話の続きと画像メッセージを読む。-s で現在のブランチの話題に限定"],
  ["wait", "任意で新しいフィードバックだけを待つ"],
  ["approve", "任意の承認メモを記録（次の提示には不要）"],
] as const) {
  const cmd = app
    .command(name, { hidden: name === "approve" || name === "wait" })
    .description(description);
  if (name === "approve")
    cmd
      .requiredOption("--round <id>", "本人が明示した投稿")
      .requiredOption("--source <text>", "本人の承認を確認した出典");
  else cmd.option("--round <id>", "投稿を指定（既定は会話全体）");
  if (name === "pull")
    cmd
      .option(
        "--context <n>",
        "直近の投稿 N 件と新着・最新返信・要確認の投稿を表示（既定は全履歴）",
      )
      .addOption(
        new Option(
          "--done <source>",
          "本人から受けた修正依頼の出典。--round 必須",
        ).hideHelp(),
      );
  if (name === "wait")
    cmd.option("--timeout <seconds>", "待機上限。時間切れは終了値 3", "300");
  if (name === "pull" || name === "wait")
    cmd.addOption(
      new Option(
        "--trust-marker",
        "本人専用の共有で approved.txt を承認として扱う",
      ).hideHelp(),
    );
  cmd.action(async (opts) => {
    const limit = opts.context === undefined ? undefined : Number(opts.context);
    check(
      limit === undefined || (Number.isSafeInteger(limit) && limit > 0),
      "--context は1以上の整数で指定してください。",
    );
    check(
      limit === undefined || !opts.round,
      "--context と --round は同時に指定できません。",
    );
    if (
      name === "pull" &&
      !options().session &&
      !opts.round &&
      !opts.done &&
      !opts.trustMarker
    ) {
      const all: Report[] = [];
      const published = sessions(root());
      for (const s of published) {
        const rounds = await pullRounds(s);
        all.push(describe(rounds, s));
      }
      report(
        all,
        limit,
        openings(root(), new Set(published.map((s) => s.target))),
      );
      return;
    }
    const s = context();
    if (name === "status" && !s.ids.length) {
      print(
        { session: s.id, closed: s.closed, round: null, rounds: [] },
        "投稿はまだありません。",
      );
      return;
    }
    check(s.ids.length, "まだ投稿がありません。まず push してください。");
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
      const indexed =
        name === "pull" && !opts.round && !manual && !opts.trustMarker;
      const results: Result[] = indexed ? await pullRounds(active) : [];
      if (!indexed)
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
      if (!indexed) settleMaps(active, results, name !== "status");
      if (
        name !== "wait" ||
        active.closed ||
        results.some((r) => r.error || (r.fresh && r.state === "feedback"))
      ) {
        report([describe(results, active, name === "status")], limit);
        return;
      }
      if (Date.now() >= deadline) {
        report([describe(results, active)], limit);
        process.exitCode = 3;
        return;
      }
      await delay(Math.min(1000, deadline - Date.now()));
    }
  });
}
app
  .command("close", { hidden: true })
  .description("会話への投稿を終了。履歴と後から届く返信は保持")
  .requiredOption("--yes", "終了を確認")
  .action(() => {
    const result = close(context());
    print(result, result.session + " を終了しました。投稿と返信は残ります。");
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

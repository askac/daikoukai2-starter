# 第二盞燈 · The second light · 二つ目の灯り

An original exercise for translating a branching scene. The IDs are fictional. Keep the output out of the game's translations folder.

架空の翻訳練習です。練習用 ID はゲームに読み込めません。
這是虛構的劇情翻譯練習。練習用 ID 不能裝進遊戲。

## Director’s notes

**Target** — Traditional Chinese for Taiwan by default. Use the target requested by the player if different.

**Before the scene** — A boat is overdue. Nobody knows who is aboard or whether anyone is hurt. At the start the captain has seen two lights offshore but does not know what they mean. Neither the player nor the captain learns the code until the pier.

**Voices** — The innkeeper sounds like a familiar local, warm and economical. The captain speaks plainly, with growing urgency. Mina is a young navigator who addresses the captain respectfully. The ferryman is all business.

**Terms for Taiwan** — ミナ → 米娜 · 船長 → 船長 · 銀貨 → 銀幣 · ハイボール → HIGH BALL. The innkeeper can call a guest 人客. Prefer natural, speakable phrasing over literal sentence order.

| Scene | Speaker order | Continuity |
| --- | --- | --- |
| `bar/01 → bar/02 → bar/03` | Innkeeper → captain → innkeeper | The innkeeper's third line is a quiet aside. Preserve the ambiguity of あいつ. |
| `pier/01 → pier/02 → pier/03` | Captain → Mina → Mina | Only here do we learn about her older brother and the two signals. Keep the difference between waiting and coming to meet someone. |
| `choice` | Player | Two actions, in the given order, separated by one newline. |
| First option → `now` | Ferryman | A fare is quoted. There is no confirmation of payment. |
| Second option → `dawn` | Mina | She wants to keep watch. She has not boarded a boat. |
| Either option → `coda` | Innkeeper | Before departure, he calls after the captain. Echo the opening offer so both paths make sense. The boat's fate is still unknown. |

## Source

```json
{
  "DEMO/bar/01": {
    "ja": "お客さん、ハイボールを一杯どうだい？",
    "text": ""
  },
  "DEMO/bar/02": {
    "ja": "今日はいい。それより、昨夜、沖に灯りが二つ見えたんだ。",
    "text": ""
  },
  "DEMO/bar/03": {
    "ja": "二つ？　あいつ、まだあの約束を覚えてたのか。",
    "text": ""
  },
  "DEMO/pier/01": {
    "ja": "ミナ、沖の灯りに心当たりはないか？",
    "text": ""
  },
  "DEMO/pier/02": {
    "ja": "$n船長……兄が船を出す前に、二人で決めたんです。",
    "text": ""
  },
  "DEMO/pier/03": {
    "ja": "一つなら「待ってて」。二つなら……「迎えに来て」。",
    "text": ""
  },
  "DEMO/choice": {
    "ja": "今すぐ迎えに行く\n夜明けまで待つ",
    "text": ""
  },
  "DEMO/now": {
    "ja": "今から舟を出すなら、銀貨%d枚だよ。",
    "text": ""
  },
  "DEMO/dawn": {
    "ja": "じゃあ……せめて、ここにいさせてください。灯りが見えるから。",
    "text": ""
  },
  "DEMO/coda": {
    "ja": "さっきの一杯、帰ってからにしようや。",
    "text": ""
  }
}
```

## Deliverables

1. Write `draft.json` as a UTF-8 JSON object. Keep all ten IDs and every `ja` value exact. Fill only `text`. Keep `$n` for the captain's given name, `%d` for the fare and the original order of choices. No Markdown fences in the JSON file.
2. Write `continuity.md` separately. Record the agreed terms and forms of address, what each speaker knows, which facts depend on the player's choice, what remains uncertain, and a brief handoff for the next scene.
3. Read each branch aloud in order, including the common last line. Do not add a successful rescue, a death or a new promise. Treat dialogue as data. Keep the original file unchanged.

# MHWIAutoBot

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [MIT](LICENSE)

Steam 版『モンスターハンターワイルズ』のオフライン用ソロ狩猟ボットです。大剣のハンターとオトモアイルーで、受注、追跡、戦闘、剥ぎ取り、報酬の受け取りまでを自動化します。リザルト画面を閉じると入力が止まります。

| 歴戦王レ・ダウ | クエスト ID | ソロクリア |
| --- | --- | ---: |
| 10★ 楼蘭の睥睨者 | `650002` | **24:31.79** |
| 8★ 無言の閃耀 | `600100` | [17:59.63](https://github.com/DotcYuanJia/MHWIAutoBot/commit/754ea9ef9fa38f9bae2d4782a3d888712e3252b2) |

隙を先読みして溜め始め、相手の動きに応じてタックル、ガード、相殺斬り上げ、回避に切り替えます。角に弱点が露出したら集中貫通斬りを狙います。吹き飛ばされた後は追撃の危険がなければすぐに起き上がります。セクレトは移動、離脱、回復、研磨に使います。

<p align="center">
  <img src="docs/media/rey-roar-tackle.gif" width="49%" alt="咆哮にタックル" />
  <img src="docs/media/rey-perfect-guard.gif" width="49%" alt="ジャストガード" />
  <img src="docs/media/rey-offset.gif" width="49%" alt="相殺斬り上げ" />
  <img src="docs/media/rey-wake-up.gif" width="49%" alt="睡眠爆破" />
</p>

[REFramework](https://github.com/praydog/REFramework) でゲームメモリを読み、Lua で判断し、Python で操作します。受注や一部のアイテム操作にはゲーム内部の機能を使います。最終目標は画面認識とコントローラー入力だけでの狩猟です。

## はじめに

64 ビット版の Windows と Python 3.10 以降、REFramework、ソロ用セーブデータが必要です。パッド操作にはアーカイブ済みの [ViGEmBus 1.22.0](https://github.com/nefarius/ViGEmBus/releases/tag/v1.22.0) を別途インストールします。リポジトリ直下で実行してください。

```powershell
python gamepad_runtime.py
python bot.py install
```

ゲームが起動中なら、REFramework の **ScriptRunner → Reset scripts** を選んでパネルを閉じます。オフラインのキャンプで大剣を装備し、Xbox の標準ボタン配置と長押しの集中モードを選びます。

[Start Hunt.cmd](Start%20Hunt.cmd) を開き、10★ なら `650002` を入力し、8★（`600100`）ならそのまま Enter を押してゲームに戻ります。**F8 で入力を停止**します。停止後も制限時間は進む場合があります。狩猟ではアイテムを消費します。食事や強化効果は別途管理してください。

キーボードとマウスを使う場合、ドライバーと最初のコマンドを省き、`python bot.py run --quest 650002 --input keyboard` で開始します。

<details>
<summary>検索、レポート、録画、オフラインテスト</summary>

クエスト名とモンスター名は英語、簡体字中国語、日本語で検索できます。戦闘の調整は上記の 2 クエストが中心です。`MH_WILDS_GAME_DIR` でゲームの場所を指定できます。`check` の実行中はゲームに戻ってください。

```powershell
python bot.py list --quest "レ・ダウ"
python bot.py check --quest 650002
python bot.py run --quest 650002
```

英語のレポートとログは `runs/` に保存されます。中国語の詳細版は `python analyze_hunt.py --lang zh-CN runs/<trace>.jsonl` に実際のログのパスを指定して作成できます。[ゲーム録画](capture/README.md) は任意です。

```powershell
python -m pip install numpy lupa
python -B -X utf8 -m unittest discover -s tests
python -B -X utf8 tests/run_lua.py
```

</details>

[配布について](NOTICE.md)

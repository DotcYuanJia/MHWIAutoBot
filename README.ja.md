# MHWIAutoBot

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [MIT](LICENSE)

Steam 版『モンスターハンターワイルズ』のオフライン用ソロ狩猟ボットです。大剣のハンターとオトモアイルーで、受注から狩猟、剥ぎ取り、報酬の受け取り、帰還までを自動で進めます。

**歴戦王レ・ダウ · クエスト `600100` · 18分30秒40 · 力尽きた回数 0** · [実戦で使用した版](https://github.com/DotcYuanJia/MHWIAutoBot/commit/20bca911998cb9a5fed4af51aae50c32855328b8)

仮想 Xbox コントローラーが標準になりました。翼の連続なぎ払いと折り返し滑空に合わせて位置を調整し、相殺斬り上げ、ガード、追撃を使い分けます。その後のガードと溜め斬りの調整はオフラインテストのみです。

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

`Start Hunt.cmd` を開き、クエスト ID を入力するか Enter で `600100` を選び、ゲームに戻ります。**F8 で入力を停止**します。停止後もクエストの時間は進む場合があります。狩猟ではアイテムを消費します。

キーボードとマウスを使う場合、ドライバーと最初のコマンドを省き、`python bot.py run --quest 600100 --input keyboard` で開始します。

<details>
<summary>その他のコマンドとオフラインテスト</summary>

`MH_WILDS_GAME_DIR` でゲームのフォルダーを指定できます。`check` の実行中はゲームに戻ってください。

```powershell
python bot.py list --quest 600100
python bot.py check --quest 600100
python bot.py --help
```

```powershell
python -m pip install numpy lupa
python -B -X utf8 -m unittest discover -s tests
python -B -X utf8 tests/run_lua.py
```

</details>

以前の映像 · [咆哮](docs/media/roar-tackle.gif) · [回避](docs/media/claw-bite.gif) · [ブレス](docs/media/fire-dodge.gif) · [配布について](NOTICE.md)

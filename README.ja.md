# MHWIAutoBot

[English](README.md) · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [MIT](LICENSE)

Steam 版『モンスターハンターワイルズ』のオフライン用ソロ狩猟ボットです。大剣のハンターとオトモアイルーで、受注から狩猟、剥ぎ取り、報酬の受け取り、帰還までを自動で進めます。

**歴戦王レ・ダウ · クエスト `600100` · 17分59秒63 · 力尽きた回数 0** · [実戦で使用した戦闘コード](https://github.com/DotcYuanJia/MHWIAutoBot/commit/754ea9ef9fa38f9bae2d4782a3d888712e3252b2)

戦闘判断を段階ごとに分割しました。空中からのレールガンに合わせて着地点に回り込み、露出した弱点や傷口には集中貫通斬りを使います。睡眠時には真・溜め斬りの最終段で頭部を狙います。その後の強なぎ払いからの連携、防御のタイミング、地形に応じた経路選択の修正は、ログの再生でのみ確認しています。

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

既定のクエストは `600100` です。他のクエストでは個別に戦闘の検証が必要です。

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

[配布について](NOTICE.md)

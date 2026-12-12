# 聴取考古学

SpotifyのExtended Streaming Historyから、あの日の再生・時代の移り変わり・埋もれた名曲・スキップの癖を掘り起こします。履歴は端末内でのみ処理します。

## Web版（GitHub Pages）

https://gata272.github.io/Temporary3/

単一の `index.html` で動きます。外部CDN・外部フォント・外部画像は使っていません。
入力や読み込んだファイルはブラウザ内でのみ処理され、サーバーへ送信されません
（外部APIを使う機能がある場合は、画面内にその旨を明記しています）。

## IPA版

`ios/` 以下にSwiftUIアプリのソースがあります。GitHub Actions（`.github/workflows/build-ipa.yml`）が
未署名IPAをビルドし、成果物として添付します。タグ（`v*`）を打つとReleaseにも添付されます。
受け取ったIPAはLiveContainerへ入れて使ってください。アイコンはビルド時に生成されます。

## データ

記録や設定は端末内（ブラウザのlocalStorage／アプリ内保存）のみです。
大事な記録は各アプリの書き出し機能でJSON等に保存してください。

## 兄弟アプリ

- [IPA／ZIP出荷前検査](https://github.com/gata272/Temporary)
- [長文マイニング](https://github.com/gata272/Temporary2)
- [ガチャ履歴メモ](https://github.com/gata272/Temporary4)
- [配布ソース生成](https://github.com/gata272/Temporary5)
- [全曲制覇率](https://github.com/gata272/Temporary6)

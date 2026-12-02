# Kipple

[English](README.md)

Kipple は Mac のメニューバーから使えるクリップボード履歴アプリです。以前コピーしたテキストを検索して、もう一度貼り付けられます。

[Mac 版をダウンロード](https://github.com/nissy/kipple/releases/latest/download/Kipple.dmg)（Apple シリコン搭載の Mac、macOS 26 以降）

## できること

- よく使う文章をカテゴリで整理したり、デスクトップに付箋として貼ったりする。
- 書式の有無を選んで、複数のテキストを好きな順番で貼り付ける。
- 貼り付ける前に文章を編集したり、JSON や YAML を整形したりする。
- コピーした文章と別のアプリで選択した文章を並べて、違いを確認する。
- 画面の一部を選んで、画像の中の文字をコピーする（OCR）。
- AI の回答をクリップボード履歴に追加する。[MCP 連携ガイド](MCP.ja.md)

<img width="694" height="795" src="https://github.com/user-attachments/assets/e33910d1-d4ee-455e-865d-ae0d5bfac36d" />

## プライバシーとセキュリティ

コピー履歴の保存と画面の文字認識（OCR）は Mac 内で完結します。AI 連携はテキストの追加専用で、接続した AI から保存済みの履歴を読み取ることはできません。

## 使い始める

ダウンロードした DMG を開き、`Kipple.app` を「アプリケーション」に移して起動します。テキストをコピーしたら、メニューバーの Kipple を開き、もう一度使いたい項目を選びます。

[MIT ライセンス](LICENSE)

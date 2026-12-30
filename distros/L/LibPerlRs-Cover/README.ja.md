# LibPerlRs::Cover

[English](README.md)

[![Test](https://github.com/hkoba/perl-LibPerlRs-Cover/actions/workflows/test.yml/badge.svg)](https://github.com/hkoba/perl-LibPerlRs-Cover/actions/workflows/test.yml)

[Devel::Cover](https://metacpan.org/pod/Devel::Cover) のデータベースを書き出す、高速な Perl の
コードカバレッジ収集。

LibPerlRs::Cover は statement / subroutine / branch / condition (指定すれば pod と time も) の
カバレッジを収集し、Devel::Cover 1.52 のデータベース形式で書き出す。レポートは Devel::Cover の
`cover` コマンドをそのまま使う。収集部分は [libperl-rs](https://github.com/hkoba/libperl-rs) の
上に Rust で書いてある。

```sh
HARNESS_PERL_SWITCHES=-MLibPerlRs::Cover prove -l -r t
cover
```

## なぜ

Devel::Cover では、テストスイートの時間の大半は、テストプロセスごとに 1 度行う処理に使われる:
Devel::Cover 自身のロードと、`B` 経由でのシンボルテーブルと op 木の走査。テストスイートは
プロセスを何百も起動するので、待たされるのはこの固定費になる。LibPerlRs::Cover はこの走査を
ネイティブコードで行い、Perl のコードが要る部分 (branch / condition のテキストのための
`B::Deparse`、pod のための `Pod::Coverage`) は、データベースにまだ記録の無い sub に出会った
プロセスだけが実行する。

Plack のテストスイート (154 ファイル、199 プロセス) で statement / subroutine / branch /
condition を取った場合 (perl 5.42.3、Linux x86_64):

| | 時間 |
|---|---|
| カバレッジ無し | 20.7〜20.9 s |
| Devel::Cover 1.52 | 92.2 s |
| LibPerlRs::Cover、空のデータベースから | 28.0 s |
| LibPerlRs::Cover、2 回目以降 | 23.3〜25.7 s |
| LibPerlRs::Cover、`prove -j8`、空のデータベースから / 2 回目以降 | 5.5 s / 4.2 s |

同じスイートで、2 つのデータベースは報告する 8623 行のうち数十行を除いて一致し、その差は
どれも説明がつく。計測と比較の詳細は [docs/results.ja.md](docs/results.ja.md)。

## インストール

必要なもの:

- perl 5.32 以上 (Linux)。CI では、スレッド付きの 5.32〜5.42 とスレッド無しの 5.42 で
  ビルドとテストを行い、5.32〜5.42 のそれぞれで、Devel::Cover 自身のテスト用スクリプトでの
  結果を Devel::Cover 1.52 と比べている。上に書いた Plack での計測は、スレッド付きの 5.42
  だけで行った。Linux 以外は確認していない。
  libperl が共有ライブラリの perl であること (`perl -V:useshrplib` が `true`)。Linux の
  ディストリビューションの perl はそうなっている。`-Duseshrplib` を付けずにソースから
  ビルドした perl ではリンクの段階で失敗するので、`perl Makefile.PL` が Makefile を
  書かずに止まる。
- Rust のツールチェーン (`cargo` 1.88 以降) と、libperl-rs が `bindgen` に使う LLVM と
  libclang。
- `cover` コマンドのための Devel::Cover。収集のときには読み込まない。
- pod カバレッジを取るなら Pod::Coverage。

```sh
perl Makefile.PL
make
make test
make install
```

`make` が `cargo build --release` を実行し、共有ライブラリを perl が探す場所に置く。
`make install` は `make` が作ったものをコピーするだけなので、`sudo make install` で cargo が
root として走ることはない。

`perl Makefile.PL` はこれらの要件を調べ、足りないものがあれば Makefile を書かない。OS、共有
libperl、libclang の検査は推測なので、`LIBPERLRS_COVER_FORCE=1 perl Makefile.PL` で飛ばせる。

## 使い方

```sh
# プログラム 1 つ
perl -MLibPerlRs::Cover script.pl

# テストスイート
HARNESS_PERL_SWITCHES=-MLibPerlRs::Cover prove -l -r t

# レポート
cover
```

オプションは Devel::Cover と同じく、`=` の後ろにカンマ区切りで書く:

```sh
perl -MLibPerlRs::Cover=-db,my_db ...
perl -MLibPerlRs::Cover=-coverage,statement,subroutine ...   # 論理演算子のフックを入れない
perl -MLibPerlRs::Cover=-coverage,all ...                    # time と pod も取る
perl -MLibPerlRs::Cover=-coverage,statement,subroutine,pod-also_private-xx ...
```

対応しているオプションは `-db`、`-coverage`、`-silent`、`-blib`、`-inc`、`+inc`、`-ignore`、
`+ignore`。それ以外 (`-select`、`-dir` など) は警告して無視する。オプションと環境変数の説明は
`perldoc LibPerlRs::Cover` にある。

## Devel::Cover との差

結果は Devel::Cover 1.52 と同じになることを目指している。既知の差はモジュールのドキュメントに
並べてある。使い始める前に知っておくべきもの:

- **データベースを混ぜない。** Devel::Cover が書いたデータベースと LibPerlRs::Cover が書いた
  ものは、ファイルの中の番号づけが違う。1 つのデータベースはどちらか一方だけで使うこと。
- 1 つのデータベースは 1 組の基準のためのもの。branch / condition (や pod) を取る実行と
  取らない実行は同じデータベースを使えない。基準を変えるときはデータベースを消す。
- `bool` の overload は、カバレッジ無しのときと同じ回数だけ呼ばれる。Devel::Cover 1.52 は
  条件の値を調べるために余分に呼ぶ。
- `-select`、`-dir` には対応していない。`@INC` の外にあるファイルを全て報告する (`blib`
  ディレクトリがあるときのテストファイルと、`-ignore` / `+ignore` で指定したものを除く)。

## ドキュメント

- `perldoc LibPerlRs::Cover` — オプション、環境変数、Devel::Cover との差、制限 (英語)。
- [docs/results.ja.md](docs/results.ja.md) — 速度と Devel::Cover 1.52 との一致、比較の再現方法。
- [docs/internals.ja.md](docs/internals.ja.md) — 仕組み。

`tools/` には Devel::Cover のデータベースと比べるスクリプト、`bench/` にはベンチマークがある。
どちらも開発用で、インストールはされない。

## ライセンス

Copyright (C) 2026 Kobayasi, Hiroaki.

このライブラリはフリーソフトウェアであり、Perl 本体と同じ条件で再配布・変更できる。
全文は [LICENSE](LICENSE)。

`LibPerlRs::Cover::Deparse` と `LibPerlRs::Cover::Pod` は Devel::Cover (Paul Johnson 氏の著作物、
同じ条件) のコードに沿って書いてある。

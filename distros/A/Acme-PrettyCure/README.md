[![Actions Status](https://github.com/kan/p5-acme-prettycure/actions/workflows/ci.yml/badge.svg?branch=master)](https://github.com/kan/p5-acme-prettycure/actions?workflow=ci) [![Coverage Status](https://img.shields.io/coveralls/kan/p5-acme-prettycure/master.svg?style=flat)](https://coveralls.io/r/kan/p5-acme-prettycure?branch=master)
# NAME

Acme::PrettyCure - All about Japanese battle heroine "Pretty Cure"

# SYNOPSIS

```perl
use v5.44;
use Acme::PrettyCure;

# チームのメンバー
my @first    = Acme::PrettyCure->girls;                # ふたりはプリキュア
my @five     = Acme::PrettyCure->girls('Five');
my @allstar  = Acme::PrettyCure->girls('AllStar');     # オールスターズ

# 変身
my ($tsubomi, @buddies) = Acme::PrettyCure->girls('HeartCatch');
say $tsubomi->name;                 # 花咲つぼみ
$tsubomi->transform(@buddies);      # プリキュア・オープンマイハート!!!! ...
say $tsubomi->name;                 # キュアブロッサム

# 放送中の作品のメンバー（日付も渡せる）
my @now  = Acme::PrettyCure->now;
my @then = Acme::PrettyCure->now(on => '2010-03-01');   # ハートキャッチ

# 作品と妖精
my $work = Acme::PrettyCure->work('HeartCatch');
say $work->title;                   # ハートキャッチプリキュア!
say $tsubomi->fairy->name;          # シプレ

# 映画
my $movie = Acme::PrettyCure->movie('AllStarF');
say $movie->title;                  # 映画 プリキュアオールスターズF
my @f = Acme::PrettyCure->girls('AllStarF');    # 80 人

# 必殺技
my ($nagisa, $honoka) = Acme::PrettyCure->girls('First');
$nagisa->transform($honoka);
$nagisa->marble_screw($honoka);     # ブラックサンダー! ホワイトサンダー! ...

# 端末に画像を出す（Kitty / iTerm2 / Sixel / 半ブロック）
$tsubomi->image;

# 端末から（下の「precure コマンド」）
#   $ precure transform HeartCatch

# 誰も得をしない I18N
Acme::PrettyCure->lang('en');       # use Acme::PrettyCure lang => 'en'; でも
say $tsubomi->name;                 # Cure Blossom
say $work->title;                   # Heart Catch Precure
```

# DESCRIPTION

日本のアニメ「プリキュア」シリーズのキャラクター、チーム、作品を、Perl のオブジェクトとして扱うモジュールです。変身すると、名乗りと決め台詞を端末に（色付きで）出します。

[https://ja.wikipedia.org/wiki/プリキュアシリーズ](https://ja.wikipedia.org/wiki/プリキュアシリーズ)

# REQUIREMENTS（動作環境）

**最新の安定版の Perl だけ** を対象にしています（今は Perl 5.44）。

このモジュールのコンセプトは「最新の Perl の機能を、無駄に惜しげもなく使う」ことです。`feature 'class'` やシグネチャなど、新しい Perl で入った機能や試験的な機能を、必要かどうかにかかわらず使っていきます。そのため、古い Perl で動くようにはしません。

- 新しい安定版の Perl が出たら（例年、夏ごろ）、それに合わせて対象を上げます。前の版の Perl で動き続けることは保証しません。
- CI では、最新の安定版に加えて、開発版（今は 5.45.x）でもテストしています。試験的な機能の仕様が変わるのを、早めに見つけるためです。
- Moo は使わず、Perl 本体の `feature 'class'` で書いています。キャラクターの情報は [Acme::PrettyCure::Data](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AData) にデータとして持っています。

# 使っている Perl の機能

誇らしげに並べます。（試験的）は `use experimental` で警告を止めて使っているものです。

- `use v5.44`（5.44）

    全部のファイルの先頭。strict、warnings、say、シグネチャなどがまとめて有効になる。`1;` で終わらなくてよい（`module_true`、5.38）ので、キャラクターごとのクラスは本当に 1 行

- `class` / `field` / `method` / `ADJUST` / `:isa` / `:param`（5.38、試験的）

    [Acme::PrettyCure::Girl](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AGirl)、[Acme::PrettyCure::Team](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3ATeam)、[Acme::PrettyCure::Work](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AWork)、[Acme::PrettyCure::Fairy](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AFairy)、[Acme::PrettyCure::SuperMove](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3ASuperMove)、[Acme::PrettyCure::Style](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AStyle)、[Acme::PrettyCure::Ensemble](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AEnsemble)（必殺技とスタイルが `:isa` で継ぐ）、[Acme::PrettyCure::Image](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AImage) と、キャラクターごとのクラス。作品ごとの変身の流れは、ロールの代わりに `Team` を `:isa` で継いだクラス（futari / each / chain）

- `field :reader`、フィールドの初期値での `__CLASS__`（5.40）

    キャラクターは、`__CLASS__` から自分のデータを引く。ブライトのように別の姿のクラスでも、利用者のサブクラスでも

- `my method` と `->&`（5.42）

    外から呼べないメソッド（作品の日付の読み取り、別の姿の元の子）

- `any` 演算子（5.42、試験的）

    相方がいるか、別の姿か。List::MoreUtils の代わり

- 名前付き引数のシグネチャ（5.44、試験的）

    `now(on => $day)`、`image(protocol => 'kitty', width => 20)`。知らない名前を渡すと死ぬ

- `defer`（5.36、試験的）

    端末に DA1 を問い合わせた後、端末の設定を必ず元に戻す

- `builtin::true` / `false` / `is_bool` / `load_module` / `indexed`（5.36〜5.40）

    `is_precure` の真偽値、クラスの読み込み（UNIVERSAL::require の代わり）、Kitty の画像の分割

- 複数変数の `foreach`（5.36）、`isa` 演算子（5.36）

使いたかったが、まだ使えていないもの:

- 複数変数の `foreach` と参照エイリアス `foreach my ($k, \%v) (%h)`（5.44、試験的）

    5.44.0 では、同じループを 2 回目に通ると死ぬ。直ったら `t/90_perl_features.t` の TODO が通るので、そこで使い始める

# METHODS

## girls

```perl
my @girls = Acme::PrettyCure->girls('AllStar');
```

チーム（作品、テレビシリーズの全員の `AllStar`、またはオールスターズなどの作品をまたぐ映画）のメンバーを、[Acme::PrettyCure::Girl](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AGirl) のオブジェクトで返す。チームを省くと `First`（ふたりはプリキュア）。チームの名前は `all_series` で分かる。作品の映画の名前（`HappinessChargeMovie` など。`movies` で分かる）も渡せる。

## girl

```perl
my $nagisa = Acme::PrettyCure->girl('CureBlack');
```

キャラクターをひとり、クラスの名前（`Acme::PrettyCure::Girl::` の後ろ）で返す。いない名前は死ぬ。

## members

`girls` と同じ。

## tv\_series

```perl
my @names = Acme::PrettyCure->tv_series;
```

テレビシリーズの名前を、放送の順に返す。

## all\_series

```perl
my @names = Acme::PrettyCure->all_series;
```

テレビシリーズと、チーム（`AllStar` と、作品をまたぐ映画）の名前を返す。

## now

```perl
my @girls = Acme::PrettyCure->now;
my @girls = Acme::PrettyCure->now(on => '2010-03-01');   # ハートキャッチ
```

今日（または `on` の日。`Time::Piece` か YYYY-MM-DD）に放送中の作品のメンバーを返す。作品と作品の間の日や、データにある最後の作品より後の日は、その前の作品。最初の作品より前の日は、空。

## work

```perl
my $work = Acme::PrettyCure->work('HeartCatch');
say $work->title;               # ハートキャッチプリキュア!
say $work->first_aired->ymd;    # 2010-02-07
my @fairies = $work->fairies;   # シプレ, コフレ, ポプリ, コロン
```

作品を [Acme::PrettyCure::Work](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AWork) のオブジェクトで返す。

## works

```perl
my @works = Acme::PrettyCure->works;
```

すべての作品を、放送の順に返す。

## movie

```perl
my $movie = Acme::PrettyCure->movie('HappinessChargeMovie');
say $movie->title;              # 映画 ハピネスチャージプリキュア! 人形の国のバレリーナ
say $movie->released->ymd;      # 2014-10-11
my @girls = $movie->girls;
```

映画を [Acme::PrettyCure::Movie](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AMovie) のオブジェクトで返す。作品の映画と、オールスターズなどの作品をまたぐ映画がある。作品の映画は `$work->movies` でも分かる。

## movies

```perl
my @movies = Acme::PrettyCure->movies;
```

すべての映画を、公開の順に返す。

## allstar

```
Acme::PrettyCure->allstar;
```

テレビシリーズの全員（`AllStar`）が、作品ごとに変身する。映画だけのプリキュア（キュアエコーなど）は入らない。

## lang

```perl
use Acme::PrettyCure lang => 'en';
Acme::PrettyCure->lang('en');
say Acme::PrettyCure->lang;     # en
```

名前、題名、台詞の言語（下の「I18N」）。渡すと、その言語にする。

# precure コマンド

```
precure now                       # 今放送中の作品のメンバー（--on YYYY-MM-DD でその日）
precure works                     # テレビシリーズの一覧
precure girls Smile               # 作品やチームのメンバー（名前と、プリキュアの名前）
precure transform HeartCatch      # 変身
precure move First                # 変身して、最初の必殺技
precure allstar                   # テレビシリーズの全員が変身
precure image CureBlack           # 端末に画像を出す（--protocol、--width）
precure --lang en girls           # 英語で（下の「I18N」）
precure help                      # サブコマンドの一覧
```

`cpanm Acme::PrettyCure` で入る。チームを省くと `First`。終了コードは、成功が 0、実行中の失敗（いないチーム、いない子）が 1、引数の誤り（知らないサブコマンドやオプション）が 2 で、誤りは使い方を添えて標準エラーに出す。中身は [Acme::PrettyCure::CLI](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3ACLI)。

## Docker で試す

手元に Perl 5.44 が無くても、Docker のイメージ（`ghcr.io/kan/p5-acme-prettycure`）で `precure` を試せる。イメージの入口が `precure` なので、`docker run` の後ろにサブコマンドを書く。版ごとのタグ（`3.0.0` など）と `latest` があり、amd64 と arm64 で動く。いちばん新しい版のイメージは、リリースの間にも、中の Alpine のパッケージに脆弱性の修正が出ると作り直す。同じタグのイメージが変わるので、まったく同じイメージを使い続けるときは digest（`@sha256:...`）で指定する。

```
docker run --rm -it ghcr.io/kan/p5-acme-prettycure transform HeartCatch
docker run --rm -it ghcr.io/kan/p5-acme-prettycure --lang en girls Smile
```

`image` を試すときは、次のことに気を付ける。

- 端末の判定に使う環境変数（`TERM`、`TERM_PROGRAM`、`KITTY_WINDOW_ID`、`LC_TERMINAL`）は、`-e` で渡さないとコンテナに届かない。`TERM` は、`-t` を付けると Docker が `xterm` にするので、手元の値（`xterm-kitty` など）を使うには `-e TERM` が要る。判定できないと `halfblock` で描く。描き方は `--protocol` でも選べる。

    ```
    docker run --rm -it -e TERM -e TERM_PROGRAM -e KITTY_WINDOW_ID -e LC_TERMINAL \
        ghcr.io/kan/p5-acme-prettycure image CureBlack
    ```

- Sixel が使えるかは端末に問い合わせて判定する（DA1）ので、`-it` が要る。
- 画像は初回に公式サイトから取ってきて、コンテナの中の `~/.cache/acme-prettycure` にキャッシュする。`--rm` で消えないようにするには、そこをボリュームにする。

    ```
    docker run --rm -it -v precure-cache:/home/precure/.cache ghcr.io/kan/p5-acme-prettycure image CureBlack
    ```

イメージは、空のイメージ（scratch）に、Alpine Linux でビルドした Perl と、Perl がリンクしているライブラリだけを置いたもので、シェルが無い。`--entrypoint sh` では中に入れないので、中を調べるときは `--entrypoint perl` を使う。

```
docker run --rm --entrypoint perl ghcr.io/kan/p5-acme-prettycure -MAcme::PrettyCure -E 'say Acme::PrettyCure->VERSION'
```

# I18N

誰も得をしない I18N（[Acme::PrettyCure::I18N](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AI18N)）。既定は日本語で、出力は今までと変わらない。英語（`en`）にすると、次のように出る。

- キャラクターの名前、妖精の名前、作品と映画の題名は、公式の英語の表記（海外での配信の名前と題名。無ければ英語版の Wikipedia）。映画の題名は、公式サイトの書き方のまま大文字のものが多い。Netflix の吹き替え版（Glitter Force）の名前は使わない
- 公式の訳が無い台詞と技の名前は、訳さずにヘボン式のローマ字にする（「プリキュア・マーブル・スクリュー」は「Purikyua Māburu Sukuryū」）。漢字を含む台詞は、辞書が無いと読めないので日本語のまま

言語は `lang` か、環境変数 `ACME_PRETTYCURE_LANG` で決める。システムのロケール（`LANG`）は見ない。

# キャラクター

キャラクターは [Acme::PrettyCure::Girl](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AGirl) のオブジェクト（クラスは `Acme::PrettyCure::Girl::CureXxx`）。`name`、`human_name`、`precure_name`、`transform`、`fairy`、`form` / `powerup`、`image` などは、そちらを見てください。

# データ

作品、チーム、キャラクターの情報は [Acme::PrettyCure::Data](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AData) にあります。新しい作品を足すのは、そこへの追記と、キャラクターごとのクラスのファイル（`author/generate-girls.pl` が作る）と、テストだけです。データの整合性は `t/50_data.t` が確かめます。

# AUTHOR

Kan Fushihara &lt;kan.fushihara at gmail.com>

Kazuhiro Osawa <ko@yappo.ne.jp>

Makamaka Hannyaharamitu &lt;makamaka\[at\]cpan.org>

# SEE ALSO

`Acme::MorningMusume`, `Acme::AKB48`

# LICENSE

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

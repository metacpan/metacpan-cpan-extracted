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

# 端末に画像を出す（Kitty / iTerm2 / Sixel / 半ブロック）
$tsubomi->image;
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

    [Acme::PrettyCure::Girl](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AGirl)、[Acme::PrettyCure::Team](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3ATeam)、[Acme::PrettyCure::Work](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AWork)、[Acme::PrettyCure::Fairy](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AFairy)、[Acme::PrettyCure::Image](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AImage) と、キャラクターごとのクラス。作品ごとの変身の流れは、ロールの代わりに `Team` を `:isa` で継いだクラス（futari / each / chain）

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

チーム（作品、またはオールスターズ映画のチーム）のメンバーを、[Acme::PrettyCure::Girl](https://metacpan.org/pod/Acme%3A%3APrettyCure%3A%3AGirl) のオブジェクトで返す。チームを省くと `First`（ふたりはプリキュア）。チームの名前は `all_series` で分かる。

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

テレビシリーズと、オールスターズ映画のチームの名前を返す。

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

## allstar

```
Acme::PrettyCure->allstar;
```

オールスターズの全員が、作品ごとに変身する。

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

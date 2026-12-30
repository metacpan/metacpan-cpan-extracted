# 仕組み

[English](internals.md)

Devel::Cover が遅い主な理由は、文を数える実行時の処理ではなく、プロセスごとの固定費にある:
Devel::Cover 自身のロードと、B モジュール経由でのシンボルテーブルと op 木の走査。
テストスイートはプロセスを何百も起動するので、これが効く。LibPerlRs::Cover はこの走査を
libperl-rs の上で Rust で行い、Perl 側のコード (B::Deparse、Pod::Coverage) は、db にまだ
記録の無い sub に出会ったときだけ呼ぶ。

- **実行時**: `PpHook` で `pp_nextstate` を差し替え、op アドレスをキーにした表を 1 つ増やすだけ。
  ファイルの選別は実行時には行わない。`OpFreeHook` で、解放された op のカウントを 0 に戻す
  (同じアドレスに別の文がコンパイルされても混ざらない)。
  `pp_padrange` (複数の `my` 文を 1 op にまとめる最適化で飛ばされる文を数える) と
  `pp_exec` (exec の前に書き出す) もフックする。
- **実行時 (branch / condition)**: `cond_expr` と `and` / `or` / `dor` / `xor` / `andassign` /
  `orassign` / `dorassign` の pp を差し替える。Devel::Cover 1.52 の `cover_cond` / `cover_logop` /
  `get_condition` と同じ数え方で、op アドレスをキーにした表に「条件配列」(短絡した、右辺が真、
  右辺が偽、…) を持つ。右辺の値は、右辺の次に実行される op の `op_ppaddr` を一時的に差し替えて
  読む (1.52 と同じ方法)。1.52 と違うのは左辺の読み方で、値をもう一度調べるのではなく、
  元の pp が返した「次の op」が `op_other` かどうかで判定する。`bool` の overload や tie された
  変数を余分に呼ばない (開発版の Devel::Cover と同じ考え方)。
- **実行時 (time)**: `-coverage time` のときだけ、`pp_nextstate` のフックで時刻を読み、
  前の文から今の文までの時間を前の文に足す。
- **INIT 時**: INIT / END ブロックと、対象ファイルの名前付き sub を `Cv::refcnt_inc` で
  参照を持って覚えておく (perl は INIT / END を実行後にリストから外して解放する。名前付き sub は
  実行中に再定義・削除されても報告できるように)。
- **END 時**: main、BEGIN / CHECK / INIT / END、全ての名前付き sub とその pad の中の無名 sub を
  `CvWalker::walk_tree_from` でたどり、`Op::walk` で op 木から文を拾って表を引く。
  Devel::Cover が B と B::Deparse で行う部分。
- **書き出し**: `runs/<id>/cover.14` と `structure/<digest>` を、Devel::Cover::DB::IO と同じ規則で
  選んだ形式 (Sereal があれば Sereal、無ければ JSON) で書く。エンコーダと MD5 は自前。
- **branch / condition のテキスト**: Devel::Cover は、B::Deparse のメソッドをいくつか差し替えて
  sub を逆コンパイルし、`if (...) {...}` と印字される op を branch、`A && B` と印字される op を
  condition として、被演算子を Deparse した結果をテキストにする。どの op がどちらになるかは
  Deparse の文脈 (優先順位、文か式か) で決まるので、同じことを言うには同じように Deparse に
  聞くしかない。`LibPerlRs::Cover::Deparse` は Devel::Cover.pm のその部分を、数える処理を除いて
  写したもの。「どの op が、どの文の位置で、どんなテキストの branch / condition か」だけを返す。
  これを呼ぶのは、db にまだ記録の無い sub に出会ったプロセスだけ。記録があれば B も B::Deparse も
  読み込まない。その間は数えるのを止める (プログラムの `@INC` フックなどが余分に呼ばれたことに
  ならないように)。
- **structure の共有**: カウントは配列の位置で対応づけられるので、同じファイルを報告する
  全プロセスが位置について合意する必要がある。Devel::Cover は毎プロセス、全 structure ファイルを
  読み戻す。ここでは structure の隣に `<digest>.units` (sub ごとの文の行番号の一覧、テキスト) を置き、
  flock した上で自分の sub を探し、無いものだけ追記する。structure ファイルを書くのは
  追記があったときだけ。`cover` は名前にドットのあるファイルを読まない。
  `.units` には sub ごとの branch / condition も入る: op の位置 (`Op::walk` での順番) と種類、
  行、テキスト。2 回目以降のプロセスは、op 木を同じ順にたどって op を見つけ、表を引く。
- **pod**: Devel::Cover と同じく、sub ごとに Pod::Coverage (あれば Pod::Coverage::CountParents) に
  「そのパッケージで文書化されているか」を聞く。`LibPerlRs::Cover::Pod` は Devel::Cover.pm の
  `get_cover` のその部分を写したもの。答えは `.units` に sub ごとに記録するので、Pod::Coverage を
  読み込むのも、db にまだ記録の無い sub に出会ったプロセスだけ (1.52 は毎プロセス、対象の
  全パッケージについて聞く)。


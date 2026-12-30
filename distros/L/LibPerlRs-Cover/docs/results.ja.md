# 計測結果

[English](results.md)

(2026-12-28, perl 5.42.3 thread-multi, Devel::Cover 1.52, Linux x86_64)

LibPerlRs::Cover 0.01 (libperl-rs 0.4.11) を Devel::Cover 1.52 と比べた結果。「既知の差」の番号は
`LibPerlRs::Cover` の POD の「DIFFERENCES FROM Devel::Cover」の番号。

## 速度

Plack のテストスイート (154 ファイル、fork した子を含め 199 プロセス):

| | 時間 |
|---|---|
| 素の `prove -l -r t` | 20.7〜20.9s |
| Devel::Cover 1.52 (`-coverage statement,subroutine,branch,condition`) | 92.2s |
| LibPerlRs::Cover (既定: branch, condition 込み)、空の db から | 28.0s |
| 同、2 回目以降 (structure が db にある) | 23.3〜25.7s |
| LibPerlRs::Cover `-coverage statement,subroutine` | 22.5〜25.5s |
| LibPerlRs::Cover, `prove -j8`、空の db から / 2 回目以降 | 5.5s / 4.2s |
| Devel::Cover 1.52、上の 4 基準 + pod | 101s |
| LibPerlRs::Cover、上の 4 基準 + pod、空の db から | 32.5s |
| 同、2 回目以降 | 23.7〜24.1s |

スイート全体では、branch / condition を取る分は計測のばらつき (±1.5s) に埋もれる。
空の db からの 1 回目が遅いのは、まだ記録の無い sub に対して B::Deparse (pod を取るなら
Pod::Coverage も) を呼ぶため ([internals.ja.md](internals.ja.md))。2 回目以降は pod を取っても変わらない。

1 プロセスあたり (`/usr/bin/perl` を直接起動、15 回の最小値):

| | 素 | statement, subroutine | 既定 (+ branch, condition) | Devel::Cover 1.52 (同じ 4 基準) |
|---|---|---|---|---|
| `t/Plack-Request/params.t` | 76ms | 88ms | 88ms | 296ms |
| 同、空の db から (B::Deparse を呼ぶ) | | | 177ms | |
| `bench/hot.pl` (文 355 万回、`\|\|` 200 万回、`?:` 225 万回) | 229ms | 259ms | 391ms | 2505ms |

`bench/hot.pl` に `-coverage all` (time も取る) を付けると 500ms。

params.t での上乗せ 12ms のうち、INIT 時の処理が約 1.8ms、END 時の走査と書き出しが約 4ms
(`LIBPERLRS_COVER_TIMING=1` で表示)。残りはロードと、`$^P` による最適化抑止・フックの分。

## Devel::Cover 1.52 との一致

比較は `tools/dump-db.pl` (Devel::Cover::DB で読み、ファイル・基準・行ごとに値を並べる) の
出力の diff。同じ行の中での文の順序は比べていない。

branch と condition は、結果の数 (true / false、`!l` / `l&&!r` / `l&&r` など) を全て並べ、
条件式のテキストと種類 (`or_3` など) も比べている。

- **Devel::Cover 自身のテスト用スクリプト 124 本** (開発版の `tests/`): 108 本で 4 基準とも完全一致。
  13 本は既知の差の 1〜5 で説明がつく。`anon_line` は 1.52 側の結果が実行ごとに変わる
  (既知の差 2)。`exec_die` は Devel::Cover の内部関数を差し替えて書き出しを失敗させる
  テストで、比較の対象にならない。`multiconcat` は 1.52 側が終了せず比較できない。
  branch / condition に差が出るのは 8 本で、既知の差 1 (`class` の 3 本)、4 (`inc_sub`)、
  5 (overload の 4 本) で説明がつく。
- **Plack**: 8623 行 (うち branch / condition は 846 行) のうち、説明のつかない差は無し。
  差が出るのは次の 4 種類。
  - `lib/Plack/Util.pm:145-148` — `eval {...} || do {...}` の中の文。1.52 は報告しない (既知の差 3)。
  - `lib/Plack/Util/Accessor.pm:2` の `BEGIN` の呼び出し回数。1.52 は 165、こちらは 139。
    同じブロックの文は 1.52 でも 139 回なので、1.52 側の数え違いと見ている (原因は未確認)。
  - `lib/HTTP/Server/PSGI.pm` の 21 行 (うち branch 4 行)。リクエストボディがヘッダと同じ read で
    届くかどうかで通る経路が変わる箇所で、プロセスの速さに左右される。合計は一致する
    (176 行の branch は 1.52 が 46 + 77、こちらが 6 + 117 で、どちらも 123)。
  - `t/Plack-Middleware/stacktrace/multiple_exceptions.t:12` の `""` の overload の呼び出し回数。
    1.52 は 17、こちらは 13 (既知の差 5: 1.52 は条件の値を自分でも調べる)。
- **pod** (Pod::Coverage 0.23、CountParents あり): 上の 4 基準に pod を足して比べた。
  - コーパス 124 本: 107 本で 5 基準とも完全一致。pod の行があるのは 16 本 (46 行) で、
    pod の値に差は無い。4 基準のときから増えた差は `delete_package` だけで、1.52 は
    pod を取ると `Symbol::delete_package` のあるこのスクリプトで空の db を書く
    (Devel::Cover の GH-313。開発版では直っている)。`pod` / `pod_nocp` / `uncoverable_pod`
    (`pod-also_private-xx`、`pod-nocp-...` のオプション付き) も一致する。
  - Plack: 8870 行のうち pod は 247 行で、全て一致。全体の差は上の `Util.pm`、`Accessor.pm`、
    `multiple_exceptions.t` の 3 種類だけ。
  - 1.52 は pod を取るとき、文が 1 つも無いファイルでも sub があれば報告する
    (コーパスの `final_op`)。これも合わせてある。
- `prove -j8` での結果は、直列実行と比べて `lib/Plack/App/WrapCGI.pm` の 7 行だけが違う。
  子プロセスの終了を待つ間のループで、回数が負荷に左右される箇所。
- `cover` の text / html レポートは、この DB からそのまま生成できる (Sereal と JSON の両形式)。
  branch / condition を含む text レポートは、小さな例で 1.52 の DB からのものと一字一句同じ。

### 他の版の perl

上の数字は perl 5.42.3 でのもの。CI では同じ比較 (5 基準、既知の差の一覧は
`tools/corpus-known.txt`) を 5.32 以降の各版で行っている:

| perl | 一致 | 差 | 失敗 | 一覧に無い差 |
|---|---|---|---|---|
| 5.42 | 107 | 15 | 2 | なし |
| 5.40 | 108 | 14 | 2 | なし |
| 5.38 | 109 | 13 | 2 | なし |
| 5.36 | 111 | 11 | 2 | なし |
| 5.34 | 111 | 11 | 2 | なし |
| 5.32 | 111 | 11 | 2 | なし |

差が出るスクリプトは、`class` 機能を使う 4 本 (`class38`、`class40`、`class42`、`module_class`)
を除いて、どの版でも同じ。この 4 本は、必要な機能の無い perl ではどちらのツールでも同じ
エラーで終わるので、一致になる。失敗の 2 本は、どの版でも `cond_overload` と `multiconcat`。

## 再現

リポジトリの toplevel で実行する。`-Iblib/lib -Iblib/arch` では XSLoader が .so を見つけられず
DynaLoader に落ち、起動が約 6ms 遅くなるので、時間の計測は install 後の配置で行うこと。

```sh
# Devel::Cover のテスト用スクリプトでの突き合わせ (CORPUS/tests/ に Devel::Cover の tests/ を置く)。
# statement, subroutine, branch, condition を比べる
zsh tools/diff-corpus.zsh CORPUS WORK
# pod も比べる
COVERAGE=statement,subroutine,branch,condition,pod zsh tools/diff-corpus.zsh CORPUS WORK
# 既知の差の一覧に無いスクリプトで差が出たら失敗にする (CI で実行しているもの)
KNOWN=tools/corpus-known.txt COVERAGE=statement,subroutine,branch,condition,pod zsh tools/diff-corpus.zsh CORPUS WORK

# 実プロジェクト
HARNESS_PERL_SWITCHES="-MDevel::Cover=-db,/tmp/dc,-coverage,statement,subroutine,branch,condition" prove -l -r t
HARNESS_PERL_SWITCHES="-MLibPerlRs::Cover=-db,/tmp/rs" prove -l -r t
perl tools/dump-db.pl /tmp/dc > dc.dump    # runs をマージするので、db のコピーに対して行う
perl tools/dump-db.pl /tmp/rs > rs.dump
diff dc.dump rs.dump
```

# Review of FASTX-Reader

Overall clean, small Perl distro with good test coverage. Found several real bugs, one data-corruption, and a few security/robustness issues.

### High severity

- **`FASTX::Seq::name()` setter writes to wrong field** — `lib/FASTX/Seq.pm:108`: `$self->{seq} = $new_val` instead of `$self->{name}`. Calling `$record->name("x")` clobbers the sequence.
- **Shell injection / broken paths with gzip** — `lib/FASTX/Reader.pm:88,404`: `open ... '-|', "$GZIP_BIN -dc $self->{filename}"` interpolates the filename into a shell string. Filenames with spaces/quotes/metachars break or execute commands. Use list form: `open my $fh, '-|', $GZIP_BIN, '-dc', $filename`.
- **`getFileFormat` error handling is a no-op** — `lib/FASTX/Reader.pm:408`: `open ..., "$filename" || confess ...` — `||` binds to the filename string (always truthy), so open failure is swallowed. Should be `or confess`.
- **`FASTX::ReaderPaired` tag1/tag2 auto-pairing uses `$self->{basename}`, which is never set** — `lib/FASTX/ReaderPaired.pm:79`. Should be `dirname($self->{filename})`, and it also lacks a `/` separator.

### Medium

- **Silent FASTQ truncation treated as FASTA** — `Reader.pm:210-220`: if quality hits EOF before reaching sequence length, the record is returned as FASTA with no `qual` and counted. Corrupt input silently yields partial data.
- **Quality longer than sequence accepted** — `Reader.pm:199` uses `>=`, so a corrupted line with extra chars passes; also no equality check in the generic parser.
- **`_load_seqs` reads wrong key** — `Reader.pm:442`: `-comment => $s->{comments}` (plural) but `getRead` sets `comment` (singular). Comments are dropped in `loadseqs => 'records'`.
- **Key-name inconsistency** — `getFastqRead`/`getIlluminaRead` set `{comments}` (plural, and only the first word due to `split /\s+/`), while `getRead` sets `{comment}` (full comment). Breaks downstream code and truncates multi-word comments.
- **Generic parser uses `@`/`>` scanning** — FASTQ quality lines starting with `@` are only safe because the qual loop is length-bounded; `$c` can be undef when header is followed immediately by EOF (`Reader.pm:177-188`), producing an uninitialized warning and misclassifying.
- **`close $self->{fh}` on STDIN** — `Reader.pm:211` closes `STDIN` when reading from stdin in the FASTQ branch.
- **Binary input sets `status = 1`** — `Reader.pm:96` marks binary files as OK-ish; `fqc` then reports count 0 instead of `n/a`.
- **`_which` uses backticks** — `Reader.pm:464`; commands are internal constants so low risk, but `$self->{GZIP_BIN}` is never set (constructor sets package `our $GZIP_BIN`), so the `getFileFormat` pigz path is dead code.
- **`translate()` bounds/validation** — `Seq.pm:316-378`: genetic code tables for 7, 8, 17-20 are empty strings; out-of-range `code_number` wraps with `$code_map[-1]`; lowercase codons yield `-` because `_kmer2num` only maps uppercase.
- **`asfasta` ignores stored `line_len`** — `Seq.pm:401-408`; `line_len` is a configurable attribute but wrapping only happens when a `$len` argument is passed.
- **`rev()` calls `reverse` twice** — `Seq.pm:171`: `defined reverse($self->{qual})` always true for defined strings; just guard with `if defined $self->{qual}`.
- **`trim_until`/`trim_after` warnings** — `Seq.pm:258,278`: regex on undefined `$qual_value` warns; also they create throwaway objects via `slice` instead of mutating directly.
- **`ReaderPaired` error handling** — `getReads` returns undef silently on unpaired read (only sets `error`), and keeps returning undef on subsequent calls; line 135 autovivifies undef `$r1`/`$r2`.

### Low / polish

- `fqc` sort table labels are inverted (`string_desc` is ascending, `num_asc` is descending) — behavior matches docs by coincidence; rename to avoid future errors (`bin/fqc:190-194`).
- `fqc` ignores `GetOptions` failure (`my $_opt = GetOptions(...)`); invalid flags silently accepted.
- `fqc -p` without `-j` works but `-j -p` dies as "two formats".
- `is_fasta`/`is_fastq` use `(defined $self->{qual}) > 0`, a numeric comparison on `defined`'s return; works but fragile.
- `FASTX::Seq` accessors (`seq`, `qual`) don't re-validate seq/qual length after construction, so `asfastq` can emit mismatched output.
- Unused imports (`Data::Dumper`, `File::Basename`, `PerlIO::encoding`) in `Reader.pm`; `ScriptHelper` has `say Dumper ...` debug output in `download` (`ScriptHelper.pm:232`) and `%valid_attributes` read as `$options->{candie}` without existence check (`:251,260`).
- `FASTX::ScriptHelper::new` dies with `for my $parameter (keys %{ $args})` if `$args` is undef.
- `getFileFormat` is documented as a class method but accesses `$self->{GZIP_BIN}`; calling it as a class autovivifies a package hash.

### Suggested priorities

1. Fix `Seq::name` setter.
2. Fix gzip command construction (list-form open) in both places.
3. Fix `getFileFormat` precedence and `ReaderPaired` dirname bug.
4. Unify `comment`/`comments` keys and fix `_load_seqs`.
5. Harden FASTQ truncation/quality validation paths.

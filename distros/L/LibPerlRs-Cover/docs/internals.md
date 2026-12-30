# How it works

[日本語](internals.ja.md)

The main reason Devel::Cover is slow is not the work done while the program runs, counting
statements, but a fixed cost per process: loading Devel::Cover itself, and walking the symbol
table and the op trees through the `B` modules. A test suite starts hundreds of processes, so
this is what counts. LibPerlRs::Cover does that walk in Rust on top of libperl-rs, and calls the
Perl code it needs (B::Deparse, Pod::Coverage) only when it meets a sub the database does not
describe yet.

- **While the program runs**: a `PpHook` replaces `pp_nextstate`, and all it does is add one to an
  entry of a table keyed by the address of the op. Files are not selected at run time. An
  `OpFreeHook` sets the count of a freed op back to 0, so that another statement compiled at the
  same address does not inherit it. `pp_padrange` (to count the statements skipped by the
  optimisation that folds several `my` statements into one op) and `pp_exec` (to write the
  database before the exec) are hooked too.
- **While the program runs (branch / condition)**: the pp functions of `cond_expr` and of `and` /
  `or` / `dor` / `xor` / `andassign` / `orassign` / `dorassign` are replaced. They count the way
  `cover_cond` / `cover_logop` / `get_condition` of Devel::Cover 1.52 do: a table keyed by the
  address of the op holds a "conditional array" (short-circuited, right operand true, right
  operand false, ...). The value of the right operand is read by replacing, for a moment, the
  `op_ppaddr` of the op that runs after it, which is the method of 1.52. The left operand is read
  differently: instead of looking at the value a second time, the hook checks whether the "next
  op" returned by the original pp function is `op_other`. An overloaded `bool` or a tied variable
  is not called an extra time (the same idea as in the development version of Devel::Cover).
- **While the program runs (time)**: only with `-coverage time`, the hook on `pp_nextstate` reads
  the clock and adds the time since the previous statement to that statement.
- **At INIT**: the INIT and END blocks and the named subs of the files to report on are
  remembered, holding a reference to each (`Cv::refcnt_inc`). Perl takes INIT and END blocks off
  its lists and frees them once they have run; a named sub is kept so that it can be reported even
  when the program redefines or deletes it.
- **At END**: `CvWalker::walk_tree_from` visits main, the BEGIN / CHECK / INIT / END blocks, every
  named sub and the anonymous subs in their pads; `Op::walk` picks the statements out of each op
  tree and looks them up in the table. This is the part Devel::Cover does with B and B::Deparse.
- **Writing**: `runs/<id>/cover.14` and `structure/<digest>` are written in the format chosen by
  the rule of Devel::Cover::DB::IO (Sereal when it is installed, else JSON). The encoders and MD5
  are this module's own.
- **The text of branches and conditions**: Devel::Cover decompiles a sub with B::Deparse, a few of
  whose methods it replaces. An op that prints as `if (...) {...}` is a branch, one that prints as
  `A && B` is a condition, and the text is what Deparse made of the operands. Which op is which
  depends on the context Deparse is in (precedence, statement or expression), so the only way to
  say the same thing is to ask Deparse in the same way. `LibPerlRs::Cover::Deparse` is that part
  of Devel::Cover.pm with the counting taken out: it only says which op is a branch or a
  condition, at which statement, with which text. It is called only by a process that meets a sub
  the database does not describe yet. When every sub is described, neither B nor B::Deparse is
  loaded. Counting is paused meanwhile, so that an `@INC` hook of the program, for one, is not
  counted as called more often than it was.
- **Sharing the structure**: a count belongs to a statement by its position in an array, so all
  the processes that report on a file have to agree on the positions. Devel::Cover reads every
  structure file back in each process. Here a `<digest>.units` file sits next to the structure
  file: text, the line numbers of the statements of each sub. A process locks it, looks for its
  subs, and appends only the ones that are missing. The structure file is written only when
  something was appended. `cover` does not read files with a dot in their name.
  `.units` also has the branches and conditions of each sub: the position of the op (its place in
  the order of `Op::walk`), its kind, line and text. A later process walks the op tree in the same
  order to find the op, and looks it up in the table.
- **Pod**: as Devel::Cover does, Pod::Coverage (Pod::Coverage::CountParents when it is installed)
  is asked, sub by sub, whether the sub is documented in its package. `LibPerlRs::Cover::Pod` is
  that part of `get_cover` in Devel::Cover.pm. The answer is recorded per sub in `.units`, so
  Pod::Coverage too is loaded only by a process that meets a sub the database does not describe
  yet (1.52 asks about every package to report on, in every process).

# Design

## The question

Perl calls `$SIG{__WARN__}` or `$SIG{__DIE__}` with a text and a line. The text sometimes has the name of a variable, but not for
`$user->{plan}`, for what a sub has returned, or when there are two candidates. Everything that is missing is known at this
moment: the op that has warned or failed is still running, and its operands are still on the stack.

So nothing is added to the program. All the work is done when there is a message.

## Which op, and which values

To call the handler, perl saves `PL_op` on its savestack, and gives the handler a stack of arguments of its own.
`Pinpoint.xs` reads both:

- The op is the last `SAVEt_OP` on the savestack. Subs that the handler calls do not save another one.
- The operands are at the top of the stack before the one of the handler (`PERLSI_WARNHOOK`, `PERLSI_DIEHOOK`).

For an operator with two operands these are its left and its right one. Some ops look like one and are not: on the left of
`$hash{$key}` is a hash, and on the left of `(1, 2) x 3` a list.

Perl does not mind when `$sum` is undefined in `$sum += 1`, so only the right one counts there. For `isn't numeric`, perl has to
give the same message for a copy of the value.

The values are copied without their magic, as reading a tied variable again would run its code again.

## One op for many operators

Perl makes a single `multiconcat` of `"$x and $y"`, `$x . '-' . $y` and `$x .= $y . $z`. It has all of its arguments on
the stack, and the constant text between them in the op. It does not tell where in the source they are.

`Concatenation.pm` takes the source apart in the same way, into arguments and constants. Then it compares: there have to be
as many, and the constants have to be the same. When they are not, as for something in a string that it does not
understand, there is no answer.

What a tied variable returns is not known before its turn. So when there is one, and another argument is undefined, it is not
certain which one the message is about, and there is no answer.

## Functions with many operands

A `join` or a `say` has its operands on the stack, too, but `@names` and `name_of($user)` can be any number of values there.
`B::SourceMap` tells which operands are always a single value. So `Function.pm` counts from the last value back to the first list. The
other way needs the place of the first value. Perl has noted it as a mark, but the call of the handler has overwritten this. At the start
of a statement it is known in another way: there the stack is as it was at the start of the block. `Pinpoint.xs` looks in the tree of
ops whether anything of the statement can be on the stack in front of the function.

What is left between them belongs to the lists. With a single one, `@names contains undef`. With two, there is no answer.

Perl does not tell which operand is not a number. A `%s` can have the same text as a `%d`, so there has to be only one like this.

## Values that are defined

`Value.pm` has a table of messages such as `Illegal division by zero`, by the name of the op. Some mean a certain operand, as the right one
of a division. For others it looks at the values: which of them have a character above U+00FF, all of which need an encoding, or how many values the format of a
`sprintf` needs. The text of an object is not known without running its code, so there is no answer then.

## One op for many subscripts

Perl makes a single `multideref` of `$x->{a}[0]{b}`. When it fails, it does not tell where. But all steps before the one that
has failed have worked, and are still there. So `Pinpoint.xs` goes the same way again, and stops at the first value that cannot be
used as the next step needs it. It must not run code of the program, so it gives up at a tied variable, and at an object that is
overloaded for this.

The lexical variables are in the pad of the interrupted sub. The handler has one of its own, and has saved the other.

Of the ops that were there before, the `multideref` keeps the one that runs first. `B::SourceMap` gives each dereference with the
address of this op and its number in the chain, which together with the number of the step leads to the place.

## From an op to the source

`B::SourceMap` records the operators while perl compiles, each with the address of its op. This is only looked at when there
is a warning. As the recording has to stop for this, it does not happen while perl is compiling a file.

An address can be used again after its op is gone. So the name of the op, and the file of the message, have to be the same too.

## Which files

The program, and the modules of its own: those in `lib` and `t/lib`, and in the directories of `@INC` that are not of perl. So `-I` of perl
and of prove is enough, and there is no option for it that has to be written, too. `import` takes no arguments, to keep them for options.

Two kinds are left out: modules in a `lib/perl5`, where cpanm and carton install them, and a directory that the
current one is in, as with `-I.`, as all that is below it could be a whole home directory.

## What must not happen

- A wrong place. All that is not certain gives no answer.
- A lost message. Whatever fails in the handler, the message of perl comes out. Its text always stays as it is, also when a value is
  marked: perldiag explains each of these messages, to people and to AI.
- A changed program. `$@`, `$!`, `$.` and `$1` are as before a warning, and `$SIG{__DIE__}` is not called by the work for it. Only errors
  of perl itself get longer; objects, and what the program dies with, stay the same.

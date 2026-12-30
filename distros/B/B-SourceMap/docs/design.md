# Design

## The question

Tools that change or watch a running program, such as mutation testing, coverage and fuzzing, want to
work on ops: an op can be replaced or observed in memory, without compiling the program again. They also
have to tell a person where the op is in the source. Perl keeps the file and the line of each statement
(`cop_file` and `cop_line`), and nothing for the ops inside it.

```perl
return 0 if $member && $price >= 1000;
```

This line has two `and` ops, one from `if` and one from `&&`, and both are only known to be "on line 6".

## Why not a parser of our own

- The parser would have to follow every new version of Perl. Earlier ones stopped doing so.
- What it finds would still have to be matched with the ops.
- The MAD option of perl, which kept the source next to the ops, was not maintained and was removed in 5.22.

Perl parses the file anyway. `B::SourceMap` only listens to it.

## What it listens to

| Hook | When perl calls it | What it tells |
| --- | --- | --- |
| `PL_infix_plugin` (5.38) | for each symbol the lexer meets | where `&&`, `==`, `(` and `}` are |
| `PL_keyword_plugin` | for each word | where `if`, `and`, `x` and `eq` are |
| `PL_check` | for each op, when it is made | how far the lexer had read by then |

Every hook passes the call on, so perl does what it would have done.

## From ops to places

The parser makes an op as soon as it has read its operands. So the place the lexer had reached when an
operand without operands of its own was made, a leaf, is between two tokens of the source:

```
$member && $price >= 1000
       ^          ^      ^     the reach of each leaf
```

The operator between two operands is the token that

1. is one that the op can come from (`and` and `or` come from `&&`, `||`, `and`, `or` or a keyword),
2. starts after the reach of every leaf on the left, and ends before that of any leaf on the right,
3. is outside of all the brackets in between, which belong to one operand or the other,
4. binds the least, when perl has folded others away.

If more than one is left the answer is "ambiguous", never a guess. `if (...) { ... }` has no token between
its operands: it is the keyword before the parentheses that hold the whole condition.

## Where a condition or an expression is

The condition of `if (...)` is between two parentheses. The one of `? :` has nothing in front that tells where
it starts: `return $x ? 1 : 2` and `defined $x ? 1 : 2` are not the same. Only the parser knows, in its stack:

```
return  $x  ==  1  ?  2  :  3        when the op of ? : is made:   return  [$x == 1]  ?  2  :  3
  1     2   3   4  3  4  5  6                                        1         2      3  4  5  6
```

The number is the height of the stack with this token on top. The condition is at the height below the one of
the `?`. So it starts with the first token before the `?` that was put there or higher, with all of them higher
in between. A pair of brackets counts as one token.

The same works for `$x == 1 && $y`, and any other operator with its operands. The end is where the token starts that
the parser has read ahead, to know that the expression is complete.

- The height of a token is only known when the lexer looks for the next one.
- Strings, numbers and names such as `Foo::bar` have no hook. The op that the lexer makes for them tells of them.
- `if (...) { ... } $x ? 1 : 2`: the parser first looks at the `$` to know that no `else` follows, and the
  `if` still is in the stack. `PL_parser->expect` tells that a statement starts there.
- For the lexer a statement also starts after the block of `first { ... } @list or return`. Then `first` is still in
  the stack, below the next token. The stack also tells `if (...) { ... }` from `... if (...) || ...`.
- When the text between the token before and the first one is not empty, there is something that no hook has told
  of, such as `CORE::die`. Then the answer is that the condition is not known. It is the same with `CORE::` in
  the condition, as in `return CORE::length($x) ? 1 : 2`: the height of `return` is not known there.
- Nor is it known with a here-document in between, as nothing can be written behind its last line.

## What is dereferenced

`$x->{a}`, `$x->name` and `@{ $x }` also have an operand, but what is around it is not an operator with a height of its own. The
lexer reads the name in `->name` and in `{name}` together with the sign before it, and calls no hook in between, so the sign seems
to be one higher than it is. The number of parts that the parser has just read tells the form, and from there the sign is looked
for: the last `->`, or the bracket at the end when none is in front of it, as in `$x->{a}{b}`. The operand starts as the one of an
operator does. After a sigil it is a block, or a name.

The optimizer makes a single `multideref` of `$x->{a}[0]{b}`. All that it keeps of the ops before is the one that runs first, as its
child. So each dereference comes with the address of this op, and with the number of the ones inside of it.

## The operands of a function

`say A, B` is a list for the parser: `say` is at some height, the list is one above it, and the commas of this list are one above the
list. A comma that belongs to one of the operands, as in `say join(',', $x), 1`, is in brackets or higher. So the operands are what is
between the commas of the right height. A handle, and the parentheses of `say(...)`, make the list one higher each.

The number of the operands has to be the one of the ops. Otherwise there is no answer.

What is in front of a `=~` starts as the operand of an operator does. But the lexer makes the op of `/PATTERN/` itself, when the `=~` is on
top of the stack.

## When the ops are read

The ops of a sub or a file are looked at when perl makes its last op, `leavesub` or `leaveeval`: all of them are there,
and the optimizer has not changed any. The main program has no such op. The optimizer has a hook, but by then
`$x . '-' . $y` is a `multiconcat`. Before that, perl goes through all of the statements, which leaves the last one in
`PL_curcop`, and makes an `enter`. This is when `B::SourceMap` looks at it.

The `multiconcat` takes the place of the outermost `concat`, or of the `stringify` or the `sassign` directly around it. Which one
depends on the version of perl, so all of them are reported.

## A last check

The text at the place is compared with the token. They differ when a `#line` lies.

## Traps

Each one was a real defect of an earlier version. The tests keep them away.

- `PL_check[type](op)` may be called with a type that is not `op->op_type`. With one function for all types
  `split / /` turned into something else. There is one function for each type.
- Perl gives up the multideref optimization when `helem`, `aelem`, `exists` or `delete` has another check
  function. They are not hooked.
- When the parser needs a token more to know that an operand is complete, the lexer is already past it.
  `PL_parser->yychar` tells whether it did.
- When the lexer makes an op itself, `bufptr` still is before the token, but the line number is not.
- After a quote of several lines the line number goes back to the first one.
- With a line break in the quotes of `"$x{'...'}"` perl itself loses count of the lines, up to the end of the file. The last
  check rejects all the places after that.
- Ops that are not in the source are made late: `unstack`, `enter`, the `$_ =` of `while (<$fh>)`, and the
  `and` that ends a `foreach`.
- Perl checks every op but the ones between statements (`nextstate`). A new op often has the address of one
  that was freed, so these must not be looked up: they would get the place of the other one.
- A string eval can claim any file and line, as exception classes do. It is skipped.

## How it is checked

- `author/verify.pl` changes the source at each place, lets perl compile it again, and requires that exactly
  that op is what changed. This does not depend on how the place was found.
- It also puts parentheses around each condition, which must not change any op, and another operator in front of
  these, which must get all of the condition as its operand.
- `author/verify-dereferences.pl` puts parentheses around all that is dereferenced, and compares what `B::Deparse` makes of both.
- `author/verify-functions.pl` puts a variable of its own in the place of each operand, and looks in the ops for this variable: it has to
  be the same operand of the same function.
- `t/03_property.t` makes expressions at random, together with the places of their operators.
- `t/02_same_optree.t` compares the ops with and without the hooks.
- `t/04_again.t` lets Perl reuse the memory of many ops.
- `author/survey.pl` maps every module that is installed, to find code that no test has thought of.

## Not done yet

- Prefix operators such as `!` and `++`, calls of subs, and assignments.
- An interface in C, for tools that want the place of an op while perl compiles.
- `(0)x3`, where the lexer calls no hook for the `x`.
- `$x < $y < $z`: the second op does not hold its left operand.
- Code in a pattern, `(?{ ... })`, is not reported at all.

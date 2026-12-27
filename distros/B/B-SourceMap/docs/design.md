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

Then the text at the place is compared with the token. They differ when a `#line` lies.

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
- Ops that are not in the source are made late: `unstack`, `enter`, the `$_ =` of `while (<$fh>)`, and the
  `and` that ends a `foreach`.
- Perl checks every op but the ones between statements (`nextstate`). A new op often has the address of one
  that was freed, so these must not be looked up: they would get the place of the other one.
- A string eval can claim any file and line, as exception classes do. It is skipped.

## How it is checked

- `author/verify.pl` changes the source at each place, lets perl compile it again, and requires that exactly
  that op is what changed. This does not depend on how the place was found.
- `t/03_property.t` makes expressions at random, together with the places of their operators.
- `t/02_same_optree.t` compares the ops with and without the hooks.
- `t/04_again.t` lets Perl reuse the memory of many ops.
- `author/survey.pl` maps every module that is installed, to find code that no test has thought of.

## Not done yet

- Prefix operators (`!`, `++`), function calls and assignments.
- An interface in C, for tools that want the place of an op while perl compiles.
- `(0)x3`, where the lexer calls no hook for the `x`.
- `$x < $y < $z`: the second op does not hold its left operand.
- Code in a pattern, `(?{ ... })`, is not reported at all.

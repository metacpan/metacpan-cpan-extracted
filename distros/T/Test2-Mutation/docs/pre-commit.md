# Mutation testing before a push

This hook runs `test2-mutation` when you push. It only changes the lines of `lib/**/*.pm` that the push adds or changes, and
shows what your tests do not notice:

```
test2-mutation...........................................................Passed
- hook id: test2-mutation
- duration: 0.4s

lib/Price.pm:5:19: survived
-       return $total >= 5000 ? 0 : 500;
+       return $total > 5000 ? 0 : 500;

3 mutants: 2 killed, 1 survived. Mutation score: 67%
```

## Install

You need [prek](https://prek.j178.dev/), a single binary, or [pre-commit](https://pre-commit.com/) 3.2.0 or later, which is
written in Python. Both read the same configuration.

You also need `test2-mutation` in PATH. Install it for the same Perl as the modules of your project, as it runs your tests:

    cpanm Test2::Mutation

Add the hook to `.pre-commit-config.yaml`:

```yaml
repos:
  - repo: https://github.com/kfly8/Test2-Mutation
    rev: v0.0.5
    hooks:
      - id: test2-mutation
```

Then run this once in each clone:

    prek install --hook-type pre-push

With pre-commit, it is `pre-commit install --hook-type pre-push`.

With Git 2.54 or later, prek writes the hook to the configuration of Git, where an older Git does not see it, such as the one
of macOS in an editor. When you use both, add `--git-dir .git`.

## Options

A mutant that survives does not stop the push, as some of them do no harm. With `--strict`, which has to come first, it
does. All other options go to `test2-mutation`, such as `--jobs`, or `--blib` for a module in XS that you have built:

```yaml
      - id: test2-mutation
        args: [--strict, --jobs, "4"]
```

The push also stops when a test that it runs fails without a mutation. To push without any hook:

    git push --no-verify

## When it does not run

- For the first push of a repository, there is nothing to compare with.
- It needs the files of the push, so it skips a branch that is not checked out.

Changes that are staged but not committed are there while your tests run. Other changes are not.

Each test runs at least once, even for a single line. When your tests are slow, CI may be a better place.

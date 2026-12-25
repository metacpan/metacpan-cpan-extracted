use v5.38;
use Test2::V0;
use Storable qw(dclone);
use lib 'lib';
use GRUB::Config::Parser;
use GRUB::Config::Compiler;

sub compile_text {
    return GRUB::Config::Compiler->compile(GRUB::Config::Parser->parse($_[0]));
}

# This runner tests instruction control flow only; it is not a GRUB emulator.
sub run_ir {
    my ($program, $handlers, $state, $entry, $params) = @_;
    $handlers //= {};
    $state //= { seen => [], variables => {}, functions => {}, menus => [], steps => 0 };
    $params //= [];
    my (@slots, @loops, $status);
    $status = 0;
    my $pc = $entry // $program->{entry};
    while (1) {
        die "instruction budget exceeded\n" if ++$state->{steps} > 1000;
        my ($op, @args) = $program->{code}[$pc++]->@*;
        my $constants = $program->{constants};
        if ($op == 0 || $op == 8) {
            return ($status, $state);
        } elsif ($op == 1) {
            my $command = $constants->[$args[0]];
            my $name = $command->{name}{raw};
            push $state->{seen}->@*, $name;
            if (exists $state->{functions}{$name}) {
                my $body = $state->{functions}{$name}{address};
                ($status) = run_ir($program, $handlers, $state, $body,
                    [map { $_->{raw} } grep { $_->{type} eq 'word' } $command->{operands}->@*]);
            } else {
                die "unknown test command $name\n" if !exists $handlers->{$name};
                $status = $handlers->{$name}->($command, $state);
            }
        } elsif ($op == 2) {
            $pc = $args[0];
        } elsif ($op == 3) {
            $pc = $args[0] if $status == 0;
        } elsif ($op == 4) {
            $pc = $args[0] if $status != 0;
        } elsif ($op == 5) {
            $status = $args[0];
        } elsif ($op == 6) {
            $status = $status == 0 ? 1 : 0;
        } elsif ($op == 7) {
            my $record = $constants->[$args[0]];
            $state->{functions}{$record->{name}} = $record;
            $status = 0;
        } elsif ($op == 9) {
            push $state->{menus}->@*, $constants->[$args[0]];
            $status = 0;
        } elsif ($op == 10) {
            my ($slot, $index, $mode) = @args;
            $slots[$slot] = $mode eq 'explicit'
                ? [map { $_->{raw} } $constants->[$index]->@*] : [@$params];
        } elsif ($op == 11) {
            my ($slot, $index, $target) = @args;
            if ($slots[$slot]->@*) {
                $state->{variables}{$constants->[$index]} = shift $slots[$slot]->@*;
            } else {
                $pc = $target;
            }
        } elsif ($op == 12) {
            $slots[$args[0]] = $constants->[$args[1]]{raw};
        } elsif ($op == 13) {
            my ($slot, $index, $target) = @args;
            my $match = grep { $_->{raw} eq '*' || $_->{raw} eq $slots[$slot] }
                $constants->[$index]->@*;
            $pc = $target if !$match;
        } elsif ($op == 14) {
            undef $slots[$args[0]];
        } elsif ($op == 16) {
            $slots[$args[0]] = $status;
        } elsif ($op == 17) {
            $status = $slots[$args[0]];
        } elsif ($op == 18) {
            push @loops, $constants->[$args[0]];
        } elsif ($op == 19) {
            die "loop stack underflow\n" if !@loops;
            pop @loops;
        } elsif ($op == 20) {
            my $control = $constants->[$args[0]];
            my @words = grep { $_->{type} eq 'word' } $control->{command}{operands}->@*;
            my @values = map {
                $_->{raw} =~ /^\$(\w+)$/ ? $state->{variables}{$1} : $_->{raw}
            } @words;
            if (@values > 1 || (@values && (!defined($values[0]) || $values[0] !~ /^[0-9]+$/ || $values[0] == 0))) {
                $status = 1;
            } else {
                $status = 0;
                my $count = @values ? $values[0] : 1;
                $count = @loops if $count > @loops;
                if ($count) {
                    for (1 .. $count - 1) {
                        my $inner = pop @loops;
                        undef $slots[$_] for $inner->{owned_slots}->@*;
                    }
                    my $target = $loops[-1];
                    for my $slot ($target->{owned_slots}->@*) {
                        next if $slot == $target->{status_slot};
                        next if defined($target->{iterator_slot}) && $slot == $target->{iterator_slot};
                        undef $slots[$slot];
                    }
                    $slots[$target->{status_slot}] = 0;
                    $pc = $control->{kind} eq 'break'
                        ? $target->{break_address} : $target->{continue_address};
                }
            }
        } elsif ($op == 21) {
            $pc = $args[0] if $state->{return_pending};
        } else {
            die "unknown opcode $op\n";
        }
    }
}

my $simple = compile_text('source config.cfg tail' . "\n");
is($simple->{format}, 'GRUB-IR', 'generates the specified format');
is($simple->{version}, 5, 'uses the version that includes command blocks');
is($simple->{code}, [[1, 0], [21, 2], [0]], 'emits command, return check and main halt');
is(
    $simple->{constants}[0]{operands},
    [
        { type => 'word', raw => 'config.cfg', parts => [{ type => 'text', raw => 'config.cfg' }] },
        { type => 'word', raw => 'tail', parts => [{ type => 'text', raw => 'tail' }] },
    ],
    'preserves ordered command word operands',
);
is($simple->{constants}[0]{name}{raw}, 'source', 'source is not loaded during compilation');
is($simple->{source_map}[0]{ast_path}, '$.body.items[0].statement', 'records instruction AST paths');
my $expression = compile_text('set value=$((1 + 2))' . "\n");
is($expression->{constants}[0]{operands}[0]{parts}[1],
    { type => 'arithmetic_expression', expression => '1 + 2' },
    'arithmetic operands remain opaque expression nodes');
my $complex_words = compile_text('linux (hd0,gpt1)/vmlinuz "pre$(echo $(inner (a)))post"' . "\n");
is($complex_words->{constants}[0]{operands}[0]{raw}, '(hd0,gpt1)/vmlinuz',
    'compiler preserves a device-qualified kernel path');
is($complex_words->{constants}[0]{operands}[1]{parts},
    [
        { type => 'text', raw => '"pre' },
        { type => 'command_substitution', source => 'echo $(inner (a))' },
        { type => 'text', raw => 'post"' },
    ],
    'compiler preserves nested command substitution as inert source');
my $multiple = compile_text('echo $(first)$((2 + 3))$(second)' . "\n");
is($multiple->{constants}[0]{operands}[0]{parts},
    [
        { type => 'command_substitution', source => 'first' },
        { type => 'arithmetic_expression', expression => '2 + 3' },
        { type => 'command_substitution', source => 'second' },
    ], 'compiler preserves adjacent substitutions and arithmetic in order');
my $malformed_word = GRUB::Config::Parser->parse('echo $(inner)' . "\n");
$malformed_word->{body}{items}[0]{statement}{argument_nodes}[0]{parts}[0]{source} = 'different';
like(dies { GRUB::Config::Compiler->compile($malformed_word) },
    qr/word parts do not reconstruct raw spelling/,
    'compiler rejects a substitution inconsistent with its raw word');
like(dies { compile_text("source <<EOF\ninert body\nEOF\n") },
    qr/redirections.*unsupported/, 'rejects here-document redirection');

my $ast = GRUB::Config::Parser->parse("source file\n");
my $before = dclone($ast);
my $copied = GRUB::Config::Compiler->compile($ast);
is($ast, $before, 'compilation does not mutate the AST');
$ast->{body}{items}[0]{statement}{word_nodes}[0]{raw} = 'mutated';
is($copied->{constants}[0]{name}{raw}, 'source', 'program constants are independent of the input');

my %handlers = (
    yes => sub { 0 }, no => sub { 1 }, body => sub { 7 }, other => sub { 8 },
);
my ($status, $state) = run_ir(compile_text("no && body || other\n"), \%handlers);
is($state->{seen}, [qw(no other)], 'conditional chains short-circuit left-to-right');
is($status, 8, 'chain retains last executed operand status');

($status, $state) = run_ir(compile_text("if yes; then body; else other; fi\n"), \%handlers);
is($state->{seen}, [qw(yes body)], 'if jumps over unchosen else');
is($status, 7, 'if returns chosen body status');
($status, $state) = run_ir(compile_text("if no; then body; fi\n"), \%handlers);
is($status, 0, 'unmatched if without else returns zero');
($status, $state) = run_ir(compile_text("if no; then other; elif yes; then body; fi\n"), \%handlers);
is($state->{seen}, [qw(no yes body)], 'elif clauses retain order');

my $count = 0;
($status, $state) = run_ir(compile_text("while condition; do body; done\n"), {
    %handlers, condition => sub { ++$count < 3 ? 0 : 1 },
});
is($state->{seen}, [qw(condition body condition body condition)], 'while repeats until failure');
is($status, 1, 'while returns the terminating condition status');
($status, $state) = run_ir(compile_text("while no; do body; done\n"), \%handlers);
is($status, 1, 'zero-iteration while returns the failing condition status');
$count = 0;
($status, $state) = run_ir(compile_text("until condition; do body; done\n"), {
    %handlers, condition => sub { ++$count < 2 ? 1 : 0 },
});
is($state->{seen}, [qw(condition body condition)], 'until exits on condition success');
is($status, 0, 'until returns the successful terminating condition status');
($status, $state) = run_ir(compile_text("until yes; do body; done\n"), \%handlers);
is($status, 0, 'zero-iteration until returns the condition status');

my @values;
($status, $state) = run_ir(compile_text("for item in one two; do body; done\n"), {
    body => sub { push @values, $_[1]{variables}{item}; 6 },
});
is(\@values, [qw(one two)], 'for iterates explicit words in order');
is($status, 6, 'for returns last body status');
($status, $state) = run_ir(compile_text("for item in; do body; done\n"), \%handlers);
is($state->{seen}, [], 'explicit empty for list runs no body');
is($status, 0, 'empty for returns zero');
@values = ();
($status, $state) = run_ir(compile_text("for item; do body; done\n"), {
    body => sub { push @values, $_[1]{variables}{item}; 0 },
}, undef, undef, ['two words', 'last']);
is(\@values, ['two words', 'last'], 'implicit for uses frame arguments without splitting');
my @nested;
($status, $state) = run_ir(compile_text(<<'GRUB'), {
function inner { for j in a b; do record; done; }
for i in one two; do inner; done
GRUB
    record => sub { push @nested, "$_[1]{variables}{i}/$_[1]{variables}{j}"; 0 },
});
is(\@nested, ['one/a', 'one/b', 'two/a', 'two/b'],
    'deferred function frames keep iterator slots independent of callers');

my @break_values;
($status, $state) = run_ir(compile_text("for i in one two; do record; break; other; done\n"), {
    %handlers, record => sub { push @break_values, $_[1]{variables}{i}; 7 },
});
is(\@break_values, ['one'], 'break exits the innermost loop immediately');
is($state->{seen}, ['record'], 'break skips the remainder of the loop body');
is($status, 0, 'successful break supplies the loop status');

my @continued;
($status, $state) = run_ir(compile_text("for i in one two; do record; continue; other; done\n"), {
    %handlers, record => sub { push @continued, $_[1]{variables}{i}; 7 },
});
is(\@continued, [qw(one two)], 'continue advances each for-loop iteration');
is($state->{seen}, [qw(record record)], 'continue skips the remaining body');
is($status, 0, 'successful continue supplies the last iteration status');

my $while_count = 0;
($status, $state) = run_ir(compile_text("while condition; do record; continue; other; done\n"), {
    %handlers,
    condition => sub { ++$while_count <= 2 ? 0 : 1 },
    record => sub { 0 },
});
is($state->{seen}, [qw(condition record condition record condition)],
    'continue reevaluates the condition in a while loop');
is($status, 1, 'while continue does not mask the terminating condition status');
my $until_count = 0;
($status, $state) = run_ir(compile_text("until condition; do record; break; other; done\n"), {
    %handlers,
    condition => sub { ++$until_count; 1 },
    record => sub { 0 },
});
is($state->{seen}, [qw(condition record)], 'break exits an until loop');
is($status, 0, 'while and until break returns the break status, not the condition status');

($status, $state) = run_ir(compile_text(
    "for i in one two; do for j in a b; do record; break 2; done; other; done\n"
), { %handlers, record => sub { 0 } });
is($state->{seen}, ['record'], 'break count exits multiple nested loops');
($status, $state) = run_ir(compile_text(
    "for i in one two; do for j in a b; do record; continue 2; done; other; done\n"
), { %handlers, record => sub { 0 } });
is($state->{seen}, [qw(record record)], 'continue count advances an outer loop');

my @dynamic;
($status, $state) = run_ir(compile_text(
    "for i in one two; do for j in a b; do record; break \$levels; done; other; done\n"
), {
    %handlers, record => sub { $_[1]{variables}{levels} = 2; push @dynamic, 1; 0 },
});
is(scalar @dynamic, 1, 'loop count is evaluated at runtime');
($status, $state) = run_ir(compile_text("for i in one two; do break 99; other; done\n"), \%handlers);
is($state->{seen}, [], 'count larger than nesting exits all available loops');
($status, $state) = run_ir(compile_text("break\nbody\n"), \%handlers);
is($state->{seen}, ['body'], 'break outside a loop falls through');
($status, $state) = run_ir(compile_text("for i in one; do break 0 || body; done\n"), \%handlers);
is($state->{seen}, ['body'], 'invalid count returns failure without leaving the loop');
($status, $state) = run_ir(compile_text("for i in one; do break 1 2 || body; done\n"), \%handlers);
is($state->{seen}, ['body'], 'multiple count arguments do not transfer control');

($status, $state) = run_ir(compile_text(
    "function f { break; body; }\nfor i in one two; do f; other; done\n"
), \%handlers);
is($state->{seen}, [qw(f body other f body other)],
    'function loop-control scope does not exit the caller loop');
($status, $state) = run_ir(compile_text(
    "for i in one two; do case x in x) break ;; esac; other; done\n"
), \%handlers);
is($state->{seen}, [], 'break transfers out of a nested case and its loop');
($status, $state) = run_ir(compile_text(
    "for i in one two; do for j in a b; do if yes; then break; fi; other; done; record; done\n"
), { %handlers, record => sub { 0 } });
is($state->{seen}, [qw(yes record yes record)],
    'inner break exits only its own loop and preserves the outer iterator');
my $control_program = compile_text("for i in one; do break \$levels; done\n");
my ($control_record) = grep {
    ref($_) eq 'HASH' && ($_->{kind} // '') eq 'break'
} $control_program->{constants}->@*;
is($control_record->{command}{operands}[0]{raw}, '$levels',
    'control instruction retains its unevaluated count');
like(dies { compile_text("for i in one; do break \$levels >log; done\n") },
    qr/redirections.*unsupported/, 'rejects redirection on loop control');

($status, $state) = run_ir(compile_text("case x in x) body ;& y) other ;; esac\n"), \%handlers);
is($state->{seen}, [qw(body other)], 'case fall-through skips next pattern test');
is($status, 8, 'case returns final executed body status');
($status, $state) = run_ir(compile_text("case x in x) body ;;& y) other ;; esac\n"), \%handlers);
is($state->{seen}, ['body'], 'case retest honors next pattern');
is($status, 7, 'case tests preserve executed body status');
($status, $state) = run_ir(compile_text("case x in y) body ;; esac\n"), \%handlers);
is($status, 0, 'case without a match returns zero');
($status, $state) = run_ir(compile_text("case x in (y|x) body ;; *) other ;; esac\n"), \%handlers);
is($state->{seen}, ['body'], 'case alternatives and optional opening parenthesis compile');
($status, $state) = run_ir(compile_text("case x in x) body; esac\n"), \%handlers);
is($status, 7, 'final unterminated case arm returns its body status');

my $deferred = compile_text("if no; then function f { body; }; fi\nmenuentry Debian { other; }\n");
($status, $state) = run_ir($deferred, \%handlers);
is($state->{functions}, {}, 'unchosen function declaration does not register');
is($state->{seen}, ['no'], 'deferred menu and function bodies do not execute in main');
is(scalar $state->{menus}->@*, 1, 'menu declaration registers at runtime');
is($deferred->{code}[$state->{menus}[0]{address}][0], 1, 'registered menu points to deferred body');
($status, $state) = run_ir(compile_text("function f { body; }\nf\n"), \%handlers);
is($state->{seen}, [qw(f body)], 'runtime function invocation enters deferred code');
is($status, 7, 'function return propagates body status');

for my $text ("yes | body\n", "yes && body | other\n", "! yes | body\n",
    "function f { yes | body; }\n") {
    like(dies { compile_text($text) }, qr/pipelines.*unsupported/, 'rejects pipeline AST');
}
for my $text (">log yes\n", "yes >log\n", "yes 2>>log\n",
    "function f { yes <input; }\n") {
    like(dies { compile_text($text) }, qr/redirections.*unsupported/, 'rejects redirection AST');
}
my $inconsistent_redirection = GRUB::Config::Parser->parse("yes word\n");
$inconsistent_redirection->{body}{items}[0]{statement}{argument_nodes}[0] =
    { type => 'redirection', operator => '>', target => 'log' };
like(dies { GRUB::Config::Compiler->compile($inconsistent_redirection) },
    qr/redirections.*unsupported/, 'rejects redirection in an inconsistent argument view');
my $quoted_operators = compile_text(qq{yes 'a|b' "x>y" x\\<y\n});
is([map { $_->{raw} } $quoted_operators->{constants}[0]{operands}->@*],
    [q{'a|b'}, q{"x>y"}, q{x\<y}], 'preserves quoted or escaped operator characters');

my $old_for = GRUB::Config::Parser->parse("for x in; do body; done\n");
delete $old_for->{body}{items}[0]{statement}{explicit_in};
like(dies { GRUB::Config::Compiler->compile($old_for) }, qr/explicit_in/,
    'rejects ambiguous old for AST');
my $bad = GRUB::Config::Parser->parse("source file\n");
$bad->{body}{items}[0]{statement}{arguments}[0] = 'different';
like(dies { GRUB::Config::Compiler->compile($bad) }, qr/arguments\[0\].*inconsistent word/,
    'rejects inconsistent ordered operand views with AST path');
like(dies { GRUB::Config::Compiler->compile({
    type => 'script', body => { type => 'list', units => [{ start => 0, end => 1 }],
        items => [{ statement => { type => 'unknown' }, separators => [] }] },
}) }, qr/unsupported statement type/, 'rejects unknown statement types');
like(dies { GRUB::Config::Parser->parse("menuentry Debian >log { body; }\n") },
    qr/Menu-header redirections/, 'parser rejects menu-header information loss');

for my $program ($simple, $deferred) {
    my $main_end;
    for my $i (0 .. $program->{code}->$#*) {
        $main_end //= $i if $program->{code}[$i][0] == 0;
    }
    ok(defined $main_end, 'main program has a terminal HALT');
    for my $constant ($program->{constants}->@*) {
        next if ref($constant) ne 'HASH';
        my @addresses;
        push @addresses, $constant->{address} if exists $constant->{address};
        push @addresses, map { $_->{address} } $constant->{stages}->@*
            if exists $constant->{stages};
        for my $address (@addresses) {
            ok($address > $main_end && $address < $program->{code}->@*,
                'deferred body address is after main HALT and within code');
        }
    }
    is(scalar $program->{source_map}->@*, scalar $program->{code}->@*,
        'source map remains aligned with instructions');
}

done_testing;

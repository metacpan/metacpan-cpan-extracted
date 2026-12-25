use v5.38;

use Test2::V0;
use lib 'lib';
use GRUB::Config::Parser;

my $ast = GRUB::Config::Parser->parse(<<'GRUB');
set default="${saved_entry}"
if [ -n "$next_entry" ]; then
    source /etc/grub.d/custom.cfg
else
    menuentry 'Debian GNU/Linux' --id debian {
        linux /vmlinuz-6.1.0 root=/dev/sda1
        initrd /initrd.img-6.1.0
    }
fi
GRUB

is($ast->{type}, 'script', 'returns a script root');
is(scalar @{ $ast->{body}{items} }, 2, 'parses top-level commands');
is($ast->{body}{items}[0]{statement}{words}[0], 'set', 'keeps command words');
is($ast->{body}{items}[1]{statement}{type}, 'if', 'parses conditionals');
is(
    $ast->{body}{items}[1]{statement}{clauses}[0]{body}{items}[0]{statement}{words}[0],
    'source',
    'source remains a command in the AST',
);
is(
    $ast->{body}{items}[1]{statement}{else_body}{items}[0]{statement}{type},
    'menuentry',
    'parses menuentry blocks',
);
is(
    $ast->{body}{items}[1]{statement}{else_body}{items}[0]{statement}{body}{items}[0]{statement}{words}[0],
    'linux',
    'parses commands inside menu entries',
);

my $loop = GRUB::Config::Parser->parse("for entry in one two; do\n  echo \$entry\ndone\n");
is($loop->{body}{items}[0]{statement}{type}, 'for', 'parses for loops');
is(
    $loop->{body}{items}[0]{statement}{words},
    [qw(one two)],
    'retains for-loop words without expanding them',
);
my $controls = GRUB::Config::Parser->parse('break $count; continue 2; "break"' . "\n");
is([map { $_->{statement}{type} } $controls->{body}{items}->@*],
    [qw(break continue command)], 'only literal loop-control names become specialized nodes');
is($controls->{body}{items}[0]{statement}{argument_nodes}[0]{raw}, '$count',
    'preserves a dynamic loop count without evaluating it');
my $ordinary = GRUB::Config::Parser->parse("echo break continue\n");
is($ordinary->{body}{items}[0]{statement}{type}, 'command',
    'loop-control words in argument position remain ordinary arguments');

my $word_punctuation = GRUB::Config::Parser->parse("echo (hd0) foo(bar) !\n! yes\n");
is($word_punctuation->{body}{items}[0]{statement}{arguments}, ['(hd0)', 'foo(bar)', '!'],
    'parentheses and exclamation marks are ordinary command words');
is($word_punctuation->{body}{items}[1]{statement}{words}, ['!', 'yes'],
    'leading exclamation mark remains a command word');

my $case = GRUB::Config::Parser->parse(<<'GRUB');
case $feature in
    on|yes) set enabled=1 ;;
    *)      set enabled=0 ;;&
esac
GRUB
my $case_node = $case->{body}{items}[0]{statement};
is($case_node->{type}, 'case', 'parses case statements');
is($case_node->{value}, '$feature', 'retains case selector');
is($case_node->{arms}[0]{patterns}, [qw(on | yes)], 'retains case alternatives and patterns');
is($case_node->{arms}[0]{terminator}, ';;', 'retains case-arm terminator');
is($case_node->{arms}[1]{terminator}, ';;&', 'supports alternate case-arm terminator');
my $compact_case = GRUB::Config::Parser->parse("case x in (x|y)echo (hd0);; esac\n");
is($compact_case->{body}{items}[0]{statement}{arms}[0]{patterns}, ['(', 'x', '|', 'y'],
    'case extension keeps compact alternative delimiters');
is($compact_case->{body}{items}[0]{statement}{arms}[0]{body}{items}[0]{statement}{arguments},
    ['(hd0)'], 'case extension permits a body adjacent to the closing delimiter');
my $quoted_pattern = GRUB::Config::Parser->parse(qq{case x in 'a)b') echo ok;; esac\n});
is($quoted_pattern->{body}{items}[0]{statement}{arms}[0]{patterns}, [q{'a)b'}],
    'case delimiter scanner ignores quoted parentheses');

my $redirect = GRUB::Config::Parser->parse("echo first > /tmp/result second >> /tmp/log\n");
is(
    $redirect->{body}{items}[0]{statement}{arguments},
    [
        'first',
        { type => 'redirection', operator => '>', target => '/tmp/result' },
        'second',
        { type => 'redirection', operator => '>>', target => '/tmp/log' },
    ],
    'preserves word and redirection order without applying redirects',
);
is($redirect->{body}{items}[0]{statement}{name}, 'echo', 'separates command name from arguments');

my $fd_redirect = GRUB::Config::Parser->parse("echo value 2>error 1>&2\n");
is(
    $fd_redirect->{body}{items}[0]{statement}{arguments},
    [
        'value',
        { type => 'redirection', fd => 2, operator => '>', target => 'error' },
        { type => 'redirection', fd => 1, operator => '>&', target => '2' },
    ],
    'parses attached file-descriptor redirections',
);

my $combined_redirect = GRUB::Config::Parser->parse("echo output &>combined\n");
is(
    $combined_redirect->{body}{items}[0]{statement}{arguments}[1],
    { type => 'redirection', operator => '&>', target => 'combined' },
    'parses combined stdout and stderr redirection',
);

my $leading_redirect = GRUB::Config::Parser->parse(">log echo started\n");
is(
    $leading_redirect->{body}{items}[0]{statement}{prefix_redirections},
    [{ type => 'redirection', operator => '>', target => 'log' }],
    'preserves redirections preceding the command name',
);

my $control = GRUB::Config::Parser->parse("first | second && third || fourth\n");
my $and_or = $control->{body}{items}[0]{statement};
is($and_or->{type}, 'and_or', 'constructs an explicit conditional chain');
is($and_or->{first}{type}, 'pipeline', 'pipeline binds as the first and-or operand');
is(
    [map { $_->{name} } $and_or->{first}{commands}->@*],
    [qw(first second)],
    'preserves pipeline command order',
);
is(
    [map { $_->{operator} } $and_or->{rest}->@*],
    ['&&', '||'],
    'preserves conditional operators and order',
);
is(
    [map { $_->{pipeline}{name} } $and_or->{rest}->@*],
    [qw(third fourth)],
    'preserves each conditional operand',
);
my $right_pipeline = GRUB::Config::Parser->parse("left && right | last\n");
is(
    [map { $_->{name} } $right_pipeline->{body}{items}[0]{statement}{rest}[0]{pipeline}{commands}->@*],
    [qw(right last)],
    'groups a pipeline as the right operand of a conditional operator',
);

my $here_doc = GRUB::Config::Parser->parse("cat <<'EOF'\nsource /unread/file\nEOF\necho after\n");
is(
    $here_doc->{body}{items}[0]{statement}{redirections}[0]{here_doc_content},
    "source /unread/file\n",
    'retains here-document body as inert text',
);
is(
    $here_doc->{body}{items}[1]{statement}{words}[0],
    'echo',
    'continues parsing after here-document delimiter',
);

my $tabbed_here_doc = GRUB::Config::Parser->parse("cat <<-EOF\n\tbody\n\tEOF\necho done\n");
is(
    $tabbed_here_doc->{body}{items}[0]{statement}{redirections}[0]{here_doc_content},
    "body\n",
    'supports tab-stripping here-documents',
);

my $error = '';
eval { GRUB::Config::Parser->parse("cat <<\$delimiter\nbody\nEOF\n"); 1 }
    or $error = $@;
like($error, qr/Dynamic here-document delimiters are not supported/, 'rejects dynamic here-doc delimiters explicitly');

my $arithmetic = GRUB::Config::Parser->parse('set result=before$((1 + (2 * 3)))after' . "\n");
is(
    $arithmetic->{body}{items}[0]{statement}{word_nodes}[1]{parts}[1]{type},
    'arithmetic_expression',
    'represents arithmetic expansion as an opaque expression node',
);
is(
    $arithmetic->{body}{items}[0]{statement}{word_nodes}[1]{parts}[1]{expression},
    '1 + (2 * 3)',
    'retains arithmetic expression source without interpreting it',
);
is(
    $arithmetic->{body}{items}[0]{statement}{word_nodes}[1]{parts}[0]{raw},
    'result=before',
    'keeps text outside an arithmetic expansion as separate word content',
);
is(
    $arithmetic->{body}{items}[0]{statement}{word_nodes}[1]{parts}[2]{raw},
    'after',
    'retains trailing text after an arithmetic expansion',
);
is(
    $arithmetic->{body}{items}[0]{statement}{argument_nodes}[0]{parts}[1]{type},
    'arithmetic_expression',
    'keeps structured word expressions aligned with ordered arguments',
);

my $device = GRUB::Config::Parser->parse('linux (hd0,gpt1)/vmlinuz root=(hd1,gpt2)/root' . "\n");
is(
    $device->{body}{items}[0]{statement}{arguments},
    ['(hd0,gpt1)/vmlinuz', 'root=(hd1,gpt2)/root'],
    'preserves device-qualified paths both as words and within words',
);
my $substitution = GRUB::Config::Parser->parse(
    'echo "prefix$(echo "$(other (a))" \))suffix" $(echo (a))' . "\n"
);
my $sub_words = $substitution->{body}{items}[0]{statement}{argument_nodes};
is(
    $sub_words->[0]{parts},
    [
        { type => 'text', raw => '"prefix' },
        { type => 'command_substitution', source => 'echo "$(other (a))" \)' },
        { type => 'text', raw => 'suffix"' },
    ],
    'preserves nested substitution source and surrounding quote context',
);
is(
    $sub_words->[1]{parts},
    [{ type => 'command_substitution', source => 'echo (a)' }],
    'balances ordinary nested parentheses inside a substitution',
);
my $adjacent = GRUB::Config::Parser->parse('echo $(first)$((2 + 3))$(second)' . "\n");
is($adjacent->{body}{items}[0]{statement}{argument_nodes}[0]{parts},
    [
        { type => 'command_substitution', source => 'first' },
        { type => 'arithmetic_expression', expression => '2 + 3' },
        { type => 'command_substitution', source => 'second' },
    ], 'keeps adjacent substitutions and arithmetic as distinct parts');
my $commented = GRUB::Config::Parser->parse("echo \$(inner # ) is a comment\n next)\n");
is($commented->{body}{items}[0]{statement}{argument_nodes}[0]{parts}[0]{source},
    "inner # ) is a comment\n next",
    'does not close a substitution on a parenthesis inside a comment');
my $literal_sub = GRUB::Config::Parser->parse(q{echo '$(not-executed)'} . "\n");
is($literal_sub->{body}{items}[0]{statement}{argument_nodes}[0]{parts},
    [{ type => 'text', raw => q{'$(not-executed)'} }],
    'does not treat a single-quoted substitution as active');
like(dies { GRUB::Config::Parser->parse('echo $(outer $(inner)' . "\n") },
    qr/Unterminated command substitution at line 1, column 6/,
    'rejects unterminated nested substitutions with a location');

my $punctuation = GRUB::Config::Parser->parse("set marker=foo!bar\n");
is(
    $punctuation->{body}{items}[0]{statement}{words}[1],
    'marker=foo!bar',
    'does not split punctuation embedded in a word',
);

done_testing;

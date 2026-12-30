=pod

Which value an error about a dereference or a method call is about.

=cut

use v5.38;
use Test2::V0;

use lib 't/lib';
use Program;

my $SETUP = 'no warnings "void"; my ($r, $none, @l) = 1; our ($global, %config) = ({ tags => [1] }, db => "main");'
    . ' my $user = { name => "kay", tags => [ "a", { b => 1 } ], home => {}, id => 5 }; my %h = (a => "text", user => (bless {}, "User")); my ($i, $key) = (1, "tags");'
    . ' sub User::name { undef } sub User::self { $_[0] } sub nothing { undef } sub try :prototype(&) { my $code = shift; eval { $code->(); 1 } or print STDERR $@ }';

# Each piece of code runs on a line of the same program, with what is marked in it
sub marks_are ($name, @expected) {
    my (@lines, @marks);
    while (my ($line, $marks) = splice @expected, 0, 2) {
        push @lines, "try { $line };";
        push @marks, $marks
    }
    my @got = marks_of($SETUP, @lines);
    subtest $name => sub { is $got[$_], $marks[$_], $lines[$_] for 0 .. $#lines };
    return;
}

marks_are 'a method call' => (
    '$user->{plan}->name'                     => '$user->{plan} is undef',
    'my @l = (1, $user->{plan}->name($r, 2))' => '$user->{plan} is undef',
    '$h{user}->self->name->first'             => '$h{user}->self->name is undef',
    'my $name = "x"; nothing()->$name'        => 'nothing() is undef',
    'shift->name'                             => 'shift is undef',
    '$_->name for $none'                      => '$_ is undef',
    '$user->{tags}->push(1)'                  => '$user->{tags} is ARRAY reference',
    '$user->{name}->length'                   => '$user->{name} is "kay"',
    '$h{user}->self->age'                     => '$h{user}->self is User object',
    'No::Such->new; 1'                        => '',
    '__PACKAGE__->new; 1'                     => '',
    'my $empty = ""; $empty->name'            => '$empty is ""',
    'my $class = "User"; $class->Other::name' => '',
    '$h{user}->Other::name'                   => '',
    '$h{user}->SUPER::name'                   => '',
    'my $class = "No::Such"; $class->new'     => '$class is "No::Such"',
);

marks_are 'a chain of subscripts' => (
    '$user->{tags}{x}'                            => '$user->{tags} is ARRAY reference',
    '$user->{tags}{x}{y}[0]'                      => '$user->{tags} is ARRAY reference',
    '$user->{name}{x}'                            => '$user->{name} is "kay"',
    '$user->{tags}[1]{b}{c}'                      => '$user->{tags}[1]{b} is "1"',
    '$user->{tags}[$i]->{b}{c}'                   => '$user->{tags}[$i]->{b} is "1"',
    '$user->{tags}[$i - 1]{b}{c}'                 => '$user->{tags}[$i - 1] is "a"',
    '$user->{$key}{x}'                            => '$user->{$key} is ARRAY reference',
    'no warnings; $user->{tags}[$none]{b}'        => '$user->{tags}[$none] is "a"',
    'join ",", "text", nothing()->{x}[0]'         => 'nothing() is undef',
    '$h{a}{b}'                                    => '$h{a} is "text"',
    '$config{db}[0]'                              => '$config{db} is "main"',
    '$global->{tags}{x}'                          => '$global->{tags} is ARRAY reference',
    'nothing()->{a}{b}'                           => 'nothing() is undef',
    '$h{user}->self->{x}; $h{user}->self->[0][1]' => '$h{user}->self is User object',
    '$user->{tags}{x}{y} = 1'                     => '$user->{tags} is ARRAY reference',
    'exists $user->{name}{x}'                     => '$user->{name} is "kay"',
    'delete $user->{name}{x}'                     => '$user->{name} is "kay"',
    '$$user{name}{x}'                             => '$$user{name} is "kay"',
);

marks_are 'other dereferences' => (
    'my $n = @{ $user->{plans} }'       => '$user->{plans} is undef',
    'my $n = @$none'                    => '$none is undef',
    'push $user->{name}->@*, 1'         => '$user->{name} is "kay"',
    'keys %{ $user->{tags} }'           => '$user->{tags} is ARRAY reference',
    'my @l = $user->{tags}->@{qw(a b)}' => '$user->{tags} is ARRAY reference',
    '$user->{tags}->$*'                 => '$user->{tags} is ARRAY reference',
    '$user->{code}->(1)'                => '$user->{code} is undef',
    '$user->{name}(1)'                  => '$user->{name} is "kay"',
    '&$user(1)'                         => '$user is HASH reference',
    '&{ $user->{tags} }'                => '$user->{tags} is ARRAY reference',
);

marks_are 'the text of a value' => (
    'my $long = "x" x 40; $long->{a}'                            => '$long is "' . 'x' x 32 . '"...',
    'my $lines = "a\n\tb"; $lines->{a}'                          => '$lines is "a\n\x09b"',
    'my $wide = "\x{3042}"; binmode STDERR, ":utf8"; $wide->{a}' => "\$wide is \"\xe3\x81\x82\"",
);

marks_are 'a warning that is fatal' => (
    'use warnings FATAL => "all"; $r = 1 + $user->{age}'  => '$user->{age} is undef',
    'use warnings FATAL => "all"; $r = "a $user->{age}"'  => '$user->{age} is undef',
    'use warnings FATAL => "all"; $r = 2 * $user->{name}' => '$user->{name} is "kay"',
);

marks_are 'what is left alone' => (
    'die "Can\'t call method \"x\" on an undefined value at x"' => '',
    '$_ = q(x" on an undefined value at y); $user->$_' => '',
    'no strict "refs"; my $name = "global"; $name->{tags}{x}{y}' => '',
    'use Hash::Util "lock_keys"; my %locked = (a => 1); lock_keys(%locked); $locked{b}{x}' => '',
    '"$user->{tags}{x}"' => '',
    '$r = $user->{tags}[-3] = 1' => '',
);

my $OVERLOADED = q[package List { use overload '@{}' => sub { print STDERR "called\n"; [ 1, 'text' ] }; sub new { bless {}, shift } } my $list = { l => List->new };];
is warnings_of("use v5.38; $OVERLOADED\nmy \$r = \$list->{l}[1][0];\n"), <<'EXPECTED', 'the code of an overloaded object runs once';
called
Can't use string ("text") as an ARRAY ref while "strict refs" in use at program.pl line 2.
It has failed: 65280
EXPECTED

done_testing;

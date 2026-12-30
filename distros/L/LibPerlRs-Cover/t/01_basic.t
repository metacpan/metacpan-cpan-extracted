use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use JSON::PP ();

# Run a small program under LibPerlRs::Cover and read the database it
# writes (as JSON, which core perl can read).

my $dir = tempdir(CLEANUP => 1);

sub spew {
    my ($name, $text) = @_;
    open my $fh, ">", "$dir/$name" or die "$dir/$name: $!";
    print $fh $text;
    close $fh or die $!;
}

spew("Foo.pm", <<'EOF');
package Foo;
sub new { bless {}, shift }
sub twice {
    my ($self, $n) = @_;
    return $n * 2;
}
sub never { 1 }
1;
__END__

=head2 twice

Twice the number.

=cut
EOF

spew("main.pl", <<'EOF');
use lib ".";
use Foo;
my $o = Foo->new;
$o->twice($_) for 1 .. 3;
my ($a, $b);
my $c;
if ($o) { $c = 1 }
elsif ($a) { $c = 2 }
my $d = $a || $c;
$d = $a && $c for 1 .. 2;
EOF

my @inc = map { ("-I", $_) } grep !ref, @INC;
my $Db  = "cover_db";
my $Script = "main.pl";
sub run_once {
    my $options = join ",", "-db", $Db, @_;
    local $ENV{DEVEL_COVER_DB_FORMAT} = "JSON";
    local $ENV{HARNESS_PERL_SWITCHES};
    local $ENV{PERL5OPT};
    my $pid = fork // die "fork: $!";
    unless ($pid) {
        chdir $dir or die "chdir: $!";
        exec $^X, @inc, "-MLibPerlRs::Cover=$options", $Script;
        die "exec: $!";
    }
    waitpid $pid, 0;
    is $?, 0, "the program ran";
}

sub slurp_json {
    my $file = shift;
    open my $fh, "<", $file or die "$file: $!";
    local $/;
    JSON::PP->new->decode(<$fh>);
}

# What a run says about a file: line => [counts], by criterion.
sub by_line {
    my ($run, $file) = @_;
    my $digest    = $run->{digests}{$file} or return {};
    my $structure = slurp_json("$dir/$Db/structure/$digest");
    is $structure->{file}, $file, "structure of $file";
    my %r;
    my $s = $run->{count}{$file}{statement};
    push @{ $r{statement}{ $structure->{statement}[$_] } }, $s->[$_] for 0 .. $#$s;
    my $p = $run->{count}{$file}{pod} || [];
    $r{pod}{ $structure->{pod}[$_][1] } = $p->[$_] for 0 .. $#$p;
    my $c = $run->{count}{$file}{subroutine} || [];
    $r{subroutine}{ $structure->{subroutine}[$_][1] } = $c->[$_] for 0 .. $#$c;
    my $b = $run->{count}{$file}{branch} || [];
    $r{branch}{ join ":", $structure->{branch}[$_][0], $structure->{branch}[$_][1]{text} } = $b->[$_]
        for 0 .. $#$b;
    my $k = $run->{count}{$file}{condition} || [];
    for (0 .. $#$k) {
        my ($line, $s) = @{ $structure->{condition}[$_] };
        $r{condition}{"$line:$s->{left} $s->{op} $s->{right} ($s->{type})"} = $k->[$_];
    }
    \%r;
}

sub runs {
    my @files = sort glob "$dir/$Db/runs/*/cover.14";
    map { values %{ slurp_json($_)->{runs} } } @files;
}

run_once();
my ($run) = runs();
is_deeply $run->{collected}, [qw(branch condition statement subroutine)], "collected";

my $foo = by_line($run, "Foo.pm");
is_deeply $foo->{statement},
    { 2 => [1], 4 => [3], 5 => [3], 7 => [0] },
    "statements of Foo.pm";
is_deeply $foo->{subroutine}, { new => 1, twice => 3, never => 0 }, "subs of Foo.pm";

my $main = by_line($run, "main.pl");
is_deeply $main->{statement},
    {
        1 => [1, 1, 1], 2 => [1, 1, 1],   # use = BEGIN { require; import }
        3 => [1], 4 => [1],
        5 => [1], 6 => [1],               # run by one padrange op
        7 => [1, 1],
        8 => [0],                         # the elsif condition is no statement
        9 => [1], 10 => [1],
    },
    "statements of main.pl";
# Worded by B::Deparse, as Devel::Cover has them.
is_deeply $main->{branch},
    { '7:if ($o) { }' => [1, 0], '7:elsif ($a) { }' => [0, 0] },
    "branches of main.pl";
# [left decided it, right true, right false] for ||; for &&, left
# decided it, right false, right true.
is_deeply $main->{condition},
    { '9:$a || $c (or_3)' => [0, 1, 0], '10:$a && $c (and_3)' => [2, 0, 0] },
    "conditions of main.pl";
ok !exists $foo->{branch} && !exists $foo->{condition}, "nothing to decide in Foo.pm";

# A second process finds its statements where the first one put them.
run_once();
my @runs = runs();
is scalar @runs, 2, "two runs";
is_deeply [map by_line($_, "Foo.pm")->{statement}, @runs],
    [($foo->{statement}) x 2], "both runs agree on Foo.pm";
# ... and its branches and conditions, without asking B::Deparse again.
is_deeply [map by_line($_, "main.pl"), @runs], [($main) x 2], "both runs agree on main.pl";

# Statements and subs only: the same numbers, nothing else.
$Db = "plain_db";
run_once(qw(-coverage statement subroutine));
($run) = runs();
is_deeply $run->{collected}, [qw(statement subroutine)], "collected, when asked for less";
my $plain = by_line($run, "main.pl");
is_deeply [sort keys %$plain], [qw(statement subroutine)], "... and reported";
is_deeply $plain->{statement}, $main->{statement}, "... with the same statements";

# The exit status of a program that dies is perl's own: nothing done
# for coverage leaves an errno behind for perl to make it from.
{
    spew("dies.pl", qq{die "dying, as the test wants\\n";\n});
    local $ENV{DEVEL_COVER_DB_FORMAT} = "JSON";
    local $ENV{HARNESS_PERL_SWITCHES};
    local $ENV{PERL5OPT};
    my %status;
    for my $with (0, 1) {
        my $pid = fork // die "fork: $!";
        unless ($pid) {
            chdir $dir or die "chdir: $!";
            open STDERR, ">", "/dev/null";
            exec $^X, @inc, ($with ? "-MLibPerlRs::Cover=-db,dies_db,-silent,1" : ()), "dies.pl";
            die "exec: $!";
        }
        waitpid $pid, 0;
        $status{$with} = $? >> 8;
    }
    is $status{1}, $status{0}, "a program that dies exits as it does without coverage ($status{0})";
}

# -ignore / +ignore: files whose names match are left out, be they
# loaded while the program compiles (Foo.pm) or while it runs (Late.pm).
{
    spew("Late.pm", "package Late;\nsub f { 1 }\n1;\n");
    spew("ignore.pl", qq{use lib ".";\nuse Foo;\nFoo->new;\nrequire Late;\nLate::f();\n});
    $Script = "ignore.pl";
    my $files = sub {
        $Db = shift;
        run_once(@_) for 1 .. 2;    # the second run reads the structure of the first
        map { [sort keys %{ $_->{digests} }] } runs();
    };
    is_deeply [$files->("ignore0_db")],
        [([qw(Foo.pm Late.pm ignore.pl)]) x 2], "without -ignore: every file";
    is_deeply [$files->("ignore1_db", "+ignore", "Foo")],
        [([qw(Late.pm ignore.pl)]) x 2], "+ignore Foo";
    is_deeply [$files->("ignore2_db", "+ignore", "^Late")],
        [([qw(Foo.pm ignore.pl)]) x 2], "+ignore ^Late: a file loaded at run time";
    is_deeply [$files->("ignore3_db", "-ignore", '^Foo\.pm$', "Late", "-silent", 1)],
        [(["ignore.pl"]) x 2], "-ignore with two patterns";
    ($Db, $Script) = ("cover_db", "main.pl");
}

# Time: microseconds by statement.
$Db = "timed_db";
run_once(qw(-coverage all));
($run) = runs();
is_deeply [grep $_ ne "pod", @{ $run->{collected} }],
    [qw(branch condition statement subroutine time)], "collected, with time";
my $time = $run->{count}{"main.pl"}{time};
is scalar @$time, scalar @{ $run->{count}{"main.pl"}{statement} }, "a time for every statement";
ok !grep(defined && !/^\d+$/, @$time), "... each a number of microseconds or nothing";

# Pod: whether Pod::Coverage finds each sub documented.
SKIP: {
    skip "Pod::Coverage is not installed", 7 unless eval { require Pod::Coverage; 1 };
    $Db = "pod_db";
    run_once(qw(-coverage statement subroutine pod));
    run_once(qw(-coverage statement subroutine pod));
    my @runs = runs();
    is_deeply $runs[0]{collected}, [qw(pod statement subroutine)], "collected, with pod";
    my @foo = map by_line($_, "Foo.pm"), @runs;
    is_deeply $foo[0]{pod}, { new => 0, twice => 1, never => 0 }, "pod of Foo.pm";
    # ... without asking Pod::Coverage again.
    is_deeply $foo[1], $foo[0], "both runs agree on it";
}

done_testing;

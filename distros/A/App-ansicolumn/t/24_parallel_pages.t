use v5.14;
use warnings;
use utf8;
use Test::More 0.98;

use lib './t';
use ac;

# do not read the rc file of the user
use File::Spec;
use File::Temp ();
use Encode ();
$ENV{HOME} = File::Spec->rel2abs('t/home');

binmode Test::More->builder->$_, ':utf8' for qw(output failure_output);

# -V with -P: each file is a column of pages

my $dir = File::Temp->newdir;
sub file {
    my($name, $text) = @_;
    open my $fh, '>', "$dir/$name" or die;
    print $fh $text;
    close $fh;
    "$dir/$name";
}
sub lines { my($c, $n) = @_; join '', map "$c$_\n", 1 .. $n }
my $a = file('a', lines('a', 5));
my $b = file('b', lines('b', 2));
my $c = file('c', lines('c', 3));

my @opt = (qw(-V -P4 --no-filename --border=box),
	   '--label', 'NW= %U%f%D ', '--label', 'NE= %L%n/%N%R ',
	   map { ('--mark', $_) } 'UP=^', 'DOWN=v', 'UP_END=-', 'DOWN_END=-', 'LEFT_END=-', 'RIGHT_END=-');
sub out {
    my $out = ac->new(@opt, @_)->exec('');
    $out = Encode::decode('utf8', $out) unless utf8::is_utf8($out);
    $out =~ s/\e\[[\d;]*[mK]//gr;
}

is(out('-C3', '-w48', $a, $b, $c), <<'END', 'the pages go on below in their column');
┌─ -av  -1/3> ─┐┌─ -b-  <1/1> ─┐┌─ -cv  <1/2- ─┐
│ a1           ││ b1           ││ c1           │
│ a2           ││ b2           ││ c2           │
└──────────────┘└──────────────┘└──────────────┘
┌─ ^av  -2/3> ─┐┌──────────────┐┌─ ^c-  <2/2- ─┐
│ a3           ││              ││ c3           │
│ a4           ││              ││              │
└──────────────┘└──────────────┘└──────────────┘
┌─ ^a-  -3/3> ─┐┌──────────────┐┌──────────────┐
│ a5           ││              ││              │
│              ││              ││              │
└──────────────┘└──────────────┘└──────────────┘
END

is(out('-C2', '-w32', $a, $b, $c), <<'END', 'the files which do not fit are below');
┌─ -av  -1/3> ─┐┌─ -bv  <1/1- ─┐
│ a1           ││ b1           │
│ a2           ││ b2           │
└──────────────┘└──────────────┘
┌─ ^av  -2/3> ─┐┌──────────────┐
│ a3           ││              │
│ a4           ││              │
└──────────────┘└──────────────┘
┌─ ^av  -3/3> ─┐┌──────────────┐
│ a5           ││              │
│              ││              │
└──────────────┘└──────────────┘
┌─ ^cv  -1/2- ─┐
│ c1           │
│ c2           │
└──────────────┘
┌─ ^c-  -2/2- ─┐
│ c3           │
│              │
└──────────────┘
END

subtest 'no labels' => sub {
    my $out = ac->new(qw(-V -P4 -w32 --no-filename --border=none --inset=0), $a, $b)->exec('');
    is_deeply([ map { s/\s+\z//r } $out =~ /^(.*)\n/mg ],
	      [ 'a1              b1', 'a2              b2', 'a3', 'a4', 'a5', '', '', '' ], 'the lines');
};

subtest 'names above' => sub {
    my $out = ac->new(qw(-V -P4 -C2 -w32 --filename), $a, $b, $c)->exec('');
    is(() = $out =~ /^:/mg, 2, 'once for the files in a row');
};

# as without -V
is(() = out('-w32', file('f', "1\n\f2\n\f3\n"), $b) =~ m{/3}g, 3, 'a form feed ends a page');
like(out('-w32', file('e', ''), $b), qr{ -e-  -1/1>.* -b-  <1/1- }, 'an empty file has its place');
is(out('-w32', '--fillup=page', $a, $b), out('-w32', $a, $b), '--fillup=page');

unlike(ac->new(@opt, '-w32', '--no-page', $a, $b)->exec(''), qr/a5.*\n.*[^\n]*1\/1/s, '--no-page: no pages');

done_testing;

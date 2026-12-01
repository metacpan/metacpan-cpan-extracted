use v5.36;
use Test2::V0;
use Test2::Plugin::NoWarnings;

use File::Spec qw();
use File::Temp qw(tempdir);

use lib 'xt/lib';
use Programs qw(run_in write_file);

# A block with a local still in force at an await that has to wait
# aborts the whole program, with Future::AsyncAwait's panic, as the POD,
# the reference and the how-to warn. It's tried in a child process, as it
# can't be caught.
#
# It's here, rather than in t/, as it's Future::AsyncAwait's doing: a
# version that keeps a local over an await fails this, so that we hear
# of it and change the docs, but mustn't stop a user's install.

my $lib = File::Spec->rel2abs('lib');

my $PROGRAM = <<'PERL';
use v5.36;
use experimental qw(try);
use Future::AsyncAwait;
use IO::Async::Loop;
use Ekorn::Pipeline;
use Ekorn::Pipeline::Futures qw(in_futures in_futures_as_ready);

$| = 1;
our $package = 'ours';
my $loop = IO::Async::Loop->new;

# What's awaited: ready in a moment, so that the block has to wait.
sub later () { return $loop->delay_future(after => 0.01) }

my $block = async sub {
    BLOCK
};
say 'started';
try {
    say for Ekorn::Pipeline->new(STAGE(2, $block))->(qw(a b c));
}
catch ($error) {
    say "caught $error";
}
say 'ended';
PERL


# Run a program whose block, and stage, are these, giving its exit
# status, what it printed and what it wrote to STDERR.
sub run_block ($stage, $block) {
    my $dir     = tempdir(CLEANUP => 1);
    my $program = $PROGRAM =~ s( BLOCK )($block)xr =~ s( STAGE )($stage)xr;
    write_file("$dir/program.pl", $program);
    return run_in($dir, $^X, "-I$lib", 'program.pl');
}

my %aborts = (
    'a local of $_'               => 'local $_ = $_; await later; return $_;',
    'of another package variable' =>
        'local $package = 1; await later; return $_;',
    'of an element of one' => 'local $ENV{EKORN} = 1; await later; return $_;',
);

my %runs = (
    'a local of $_, but nothing to wait for' =>
        'local $_ = $_; await Future->done; return $_;',
    'a local whose scope ends before the await' =>
        'my $x = $_; { local $_ = 1 } await later; return $x;',
    'the value copied to a my'  => 'my $x = $_; await later; return $x;',
    'the value as the argument' => 'my($x) = @_; await later; return $x;',
);

for my $stage (qw(in_futures in_futures_as_ready)) {
    for my $name (sort keys %aborts) {
        my($status, $printed, $errors) = run_block($stage, $aborts{$name});
        isnt $status, 0,           "$stage, $name: the program fails";
        is $printed,  "started\n", 'with no result, and nothing caught';
        like $errors, qr( Future::AsyncAwait\ panic )x, 'by a panic';
    }
    for my $name (sort keys %runs) {
        my($status, $printed, $errors) = run_block($stage, $runs{$name});
        is [$status, $errors], [0, ''], "$stage, $name: the program runs";
        is [sort split m( \n )x, $printed], [sort qw(started a b c ended)],
            'with its results';
    }
}

done_testing;

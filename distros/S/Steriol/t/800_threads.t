use v5.36;
use Config;
use POSIX ();
use Test::More;
use Steriol::Encoder;
use Steriol::Decoder;

# Encoding and decoding in a forked child-process after the worker pool
# has run, and in several ithreads at once (when perl has them).

my $long = "\x{263a}abc" x 400_000;
my $data = { text => $long, list => [ 1 .. 100 ], n => 2**40, f => 0.5 };
my $enc  = Steriol::Encoder->new({ threads => 4 });
my $dec  = Steriol::Decoder->new({ threads => 4 });
my $doc  = $enc->encode($data);
is_deeply($dec->decode($doc), $data, 'parent: round trip with worker threads');

SKIP: {
    skip 'no fork on this platform', 1 if $^O eq 'MSWin32';
    my $pid = fork // die "fork: $!";
    if ($pid == 0) {
        my $ok = eval {
            my $back = $dec->decode($enc->encode($data));
            $back->{text} eq $long && "@{ $back->{list} }" eq "@{ $data->{list} }";
        };
        POSIX::_exit($ok ? 0 : 1);
    }
    waitpid $pid, 0;
    is($?, 0, 'forked child-process: round trip with worker threads');
}

SKIP: {
    skip 'perl has no ithreads', 2 unless $Config{useithreads};
    require threads;
    my @t = map {
        my $i = $_;
        threads->create(sub {
            my $e = Steriol::Encoder->new({ threads => 4 });
            my $d = Steriol::Decoder->new({ threads => 4 });
            my $ok = 1;
            for my $k (1 .. 5) {
                my $v = { i => $i, k => $k, text => $long, list => [ 1 .. 100 ] };
                my $b = $d->decode($e->encode($v));
                $ok &&= $b->{i} == $i && $b->{k} == $k && $b->{text} eq $long;
                $ok &&= $dec->decode($doc)->{text} eq $long;    # objects made before the thread
            }
            $ok;
        });
    } 1 .. 4;
    is(scalar(grep { $_->join } @t), 4, 'four ithreads at once');
    is_deeply($dec->decode($doc), $data, 'parent after the ithreads');
}

done_testing;

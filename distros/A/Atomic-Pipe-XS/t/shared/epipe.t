use Test2::V0;
use Atomic::Pipe;

my ($r, $w) = Atomic::Pipe->pair;

sub push_buffer {
    my ($w, $data) = @_;
    push @{$w->{out_buffer} //= []} => $data;
};

push_buffer($w, "aaaaa");
push_buffer($w, "bbbbb");
push_buffer($w, "ccccc");

ok($w->pending_output, "Have output ready to go");

$r->close();
$r = undef;

my $sigpipe = 0;
like(
    dies {
        local $SIG{PIPE} = sub { $sigpipe++ };
        $w->flush();
    },
    qr/Disconnected pipe/,
    "We saw the pipe disconnect"
);

is($sigpipe, 1, "Sigpipe handler was used") unless $w->IS_WIN32;

ok(!$w->pending_output, "Cleared pending output");

push_buffer($w, "aaaaa");

$sigpipe = 0;
like(
    dies {
        local $SIG{PIPE} = sub { $sigpipe++ };
        $w->flush();
    },
    qr/Disconnected pipe/,
    "Still disconnected"
);

ok(!$sigpipe, "No additional sigpipe") unless $w->IS_WIN32;

delete $w->{out_buffer};

subtest 'the handler of SIGPIPE dies' => sub {
    skip_all "Windows has no SIGPIPE" if $^O eq 'MSWin32';

    local $SIG{PIPE} = sub { die "from the handler\n" };

    for my $method (qw/write_message write_burst/) {
        my ($r, $w) = Atomic::Pipe->pair;
        $r->close;

        my $caught;
        my $escaped = dies {
            $caught = dies { $w->$method('hello') }
        };
        is($caught,  "from the handler\n", "an eval around $method catches the error");
        is($escaped, undef,                "the handler does not run after $method");
        is($w->pending_output, 0,          "nothing is left to send after $method");
        like(dies { $w->$method('again') }, qr/^Disconnected pipe/, "$method reports the disconnected pipe from then on");
        is(dies { undef $w }, undef, "the handler does not run when the writer goes away");
    }
};

done_testing;

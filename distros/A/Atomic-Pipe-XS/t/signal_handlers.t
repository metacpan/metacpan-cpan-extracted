use Test2::V0;

# Perl runs a deferred signal handler between two statements. Perl also calls
# DB::DB() between statements if $^P says so. This one calls $between before the
# Nth statement of the module's Perl code.
my ($countdown, $between) = (0);

BEGIN {
    $^P |= 0x02;
    $DB::single = 1;
    sub DB::DB { $between->() if caller eq 'Atomic::Pipe' && $countdown && !--$countdown }
}
use Atomic::Pipe;
use POSIX qw/SIGUSR1 SIGUSR2 SIG_BLOCK SIG_UNBLOCK sigprocmask/;

# A signal handler can run while an XS method calls one of the module's Perl
# methods. This class calls $HANDLER in the methods that a read calls, so
# these tests need no signals.
package Handled::Pipe {
    use parent -norequire, 'Atomic::Pipe';
    our $HANDLER;
    sub handle { my $code = $HANDLER or return; undef $HANDLER; $code->() }

    sub fill_buffer { my $self = shift; my $got = $self->SUPER::fill_buffer; handle(); return $got }
    sub _assemble { my $self = shift; handle(); return $self->SUPER::_assemble(@_) }
}

# This class reads with the pure-Perl fill_buffer(), which has statements.
package Perl::Pipe {
    use parent -norequire, 'Atomic::Pipe';
    sub fill_buffer { my $self = shift; return $self->_pp_fill_buffer }
}

# The writer calls Perl code to get the text of such an object.
package Handled::Text {
    use overload '""' => sub { $_[0]->(); 'hello' }, '&{}' => sub { ${$_[0]} };
    sub new { my ($class, $code) = @_; return bless \$code, $class }
}

# Perl runs signal handlers between statements. If the argument list of a call
# unblocks this signal, its handler therefore runs in the XS code.
sub blocked_signal {
    my ($signal) = @_;
    my $set = POSIX::SigSet->new($signal);
    sigprocmask(SIG_BLOCK, $set);
    kill $signal => $$;
    return $set;
}

for my $mixed (0, 1) {
    my $mode   = $mixed ? 'mixed data mode'        : 'plain mode';
    my $method = $mixed ? 'get_line_burst_or_data' : 'read_message';
    my $read   = sub { my @got = $_[0]->$method; return $got[-1] };    # without a copy of the reference
    my $error  = sub {
        eval { $_[0]->$read->{reason} } // $@;
    };

    # A new pipe, and the bytes that a writer sends for these messages
    my $setup = sub {
        my ($r, $w) = Handled::Pipe->pair(mixed_data_mode => $mixed);
        $r->blocking(0);
        $w->write_message($_) for @_;
        sysread($r->rh, my $bytes, 65536) if @_;    # on Windows, it waits if the pipe is empty
        return ($r, $w, $bytes);
    };

    subtest "$mode, the handler reads through the same object" => sub {
        my ($r, $w, $bytes) = $setup->('first', 'the second', 'third');
        syswrite($w->wh, substr($bytes, 0, $mixed ? 24 : 18, ''));    # the header, and part of the data
        $r->fill_buffer;
        syswrite($w->wh, $bytes);

        my $nested;
        $Handled::Pipe::HANDLER = sub { $nested = $read->($r) };
        is($read->($r), 'the second', 'a read whose handler took the first message gets the second');
        is($nested,     'first',      'the handler got the first');
        is($read->($r), 'third',      'the next read gets the third');

        # Without its first part, the long message goes through _assemble()
        ($r, $w, $bytes) = $setup->('x' x $r->PIPE_BUF, 'good', 'last');
        syswrite($w->wh, substr($bytes, $r->PIPE_BUF));
        $r->fill_buffer;

        $Handled::Pipe::HANDLER = sub { $nested = $read->($r) };
        like($error->($r), qr/the first part never arrived/, 'a damaged message is reported once');
        is($nested,     'good', 'the handler got the message after it');
        is($read->($r), 'last', 'the next read gets the last message');
        is($read->($r), undef,  'nothing else');
    };

    subtest "$mode, the handler reads between any two statements" => sub {
        my $big = 'x' x Atomic::Pipe->PIPE_BUF;    # two parts
        my (undef, undef, $bytes) = $setup->($big, 'hello');

        my (@wrong, $finished);
        for (my $statement = 1; !$finished; $statement++) {
            my ($r, $w) = Perl::Pipe->pair(mixed_data_mode => $mixed, read_size => length($big) / 2);
            syswrite($w->wh, $bytes);
            $w->close;

            my @got;
            $between   = sub { push @got => $read->($r) };
            $countdown = $statement;
            push @got => eval { $read->($r) } // $@ for 1 .. 3;
            ($finished, $countdown) = ($countdown, 0);

            my $got = join ', ' => map { $_ eq $big ? 'big' : $_ } sort grep { length } @got;
            push @wrong => "statement $statement: got '$got'" unless $got eq 'hello, big';
        }
        is(\@wrong, [], 'each message arrives once');
    };

    subtest "$mode, the handler drops the last reference to the object" => sub {
        my %pipe;
        ($pipe{r}, my $w) = $setup->();
        $w->write_message('hello');
        $Handled::Pipe::HANDLER = sub { delete $pipe{r} };
        is($read->($pipe{r}), 'hello', 'the read goes on');
        is(\%pipe,            {},      'the handler dropped the reader');

        ($pipe{r}, $w, my $bytes) = $setup->('x' x $w->PIPE_BUF);
        syswrite($w->wh, substr($bytes, 0, $w->PIPE_BUF));
        $w->close;
        $pipe{r}->fill_buffer;
        $Handled::Pipe::HANDLER = sub { delete $pipe{r} };
        like($error->($pipe{r}), qr/the pipe closed before the message finished/, 'a read reports an unfinished message');

        (my $r, $pipe{w}) = $setup->();
        my $text = Handled::Text->new(sub { delete $pipe{w} });
        is($pipe{w}->write_message($text), 1,       'a write goes on');
        is(\%pipe,                         {},      'the handler dropped the writer');
        is($read->($r),                    'hello', 'the message arrived');
        is($read->($r),                    undef,   'nothing else');
        ok($r->eof, 'the writer was closed');
    };
}

subtest 'the handler closes the pipe during a write' => sub {
    for my $case ([write_message => 'x' x 500_000], [write_burst => 'x' x 100]) {
        my ($method, $data) = @$case;

        # A file that the handler opens can get the descriptor of the pipe.
        open(my $file, '+>', undef) or die "Could not open a file: $!";
        my ($r, $w, $fd);
        my $setup = sub { ($r, $w) = Atomic::Pipe->pair; $fd = fileno($w->wh) };
        my $close = sub {
            $w->close;
            POSIX::dup2(fileno($file), $fd);
        };

        unless ($^O eq 'MSWin32') {    # no SIGUSR1
            $setup->();
            local $SIG{USR1} = $close;
            my $signal = blocked_signal(SIGUSR1);
            my $err    = dies { $w->$method((sigprocmask(SIG_UNBLOCK, $signal), $data)[1]) };
            like($err, qr/^Cannot call write on a /, "$method dies after a signal handler closed the pipe");
            POSIX::close($fd);
        }

        $setup->();
        my $err = dies { $w->$method(Handled::Text->new($close)) };
        like($err, qr/^Cannot call write on a /, "$method dies after an object's string overloading closed the pipe");
        POSIX::close($fd);

        is(-s $file, 0, 'nothing was written to the file that got the descriptor');
    }
};

subtest 'the handler forks during a write, and the child writes' => sub {
    skip_all "Windows has no SIGUSR1" if $^O eq 'MSWin32';

    my ($r, $w) = Atomic::Pipe->pair;
    my $child;

    # With another signal waiting, the child must queue its message first.
    local $SIG{USR2} = sub { };
    local $SIG{USR1} = sub {
        $child = fork // die "Could not fork: $!";
        return if $child;
        my $signal = blocked_signal(SIGUSR2);
        $w->write_message((sigprocmask(SIG_UNBLOCK, $signal), 'from the child')[1]);
        POSIX::_exit(0);
    };

    my $signal = blocked_signal(SIGUSR1);
    $w->write_message((sigprocmask(SIG_UNBLOCK, $signal), 'from the parent')[1]);
    waitpid($child, 0);
    $w->close;

    my @got = map { $r->read_message } 1 .. 3;
    is([sort @got], ['from the child', 'from the parent'], 'each message arrived once');
};

done_testing;

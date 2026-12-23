use Test2::V0;
use Atomic::Pipe;

# An empty message is still a message: it is sent as one part and read back
# as an empty string, in plain and mixed mode.
for my $mixed (0, 1) {
    subtest(
        $mixed ? 'mixed' : 'plain',
        sub {
            my ($r, $w) = Atomic::Pipe->pair($mixed ? (mixed_data_mode => 1) : ());
            is($w->write_message(''), 1, "sent as one part");
            $w->write_message('after');
            $w->close;
            $r->read_blocking(1);

            my @got;
            if ($mixed) {
                while (my ($type, $data) = $r->get_line_burst_or_data) { push @got => [$type, $data] }
                is(\@got, [[message => ''], [message => 'after']], "empty message arrives before the next one");
            }
            else {
                while (defined(my $msg = $r->read_message)) { push @got => $msg }
                is(\@got, ['', 'after'], "empty message arrives before the next one");
            }
        }
    );
}

done_testing;

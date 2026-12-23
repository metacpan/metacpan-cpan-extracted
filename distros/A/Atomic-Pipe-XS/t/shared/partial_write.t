use Test2::V0;
use Atomic::Pipe;
use Symbol qw/gensym/;

# If the system takes only part of a frame, the writer croaks and drops the
# frame, so a later flush() does not send it again after the fragment. The
# write handle is a tied handle that accepts only 3 bytes on the first write.
# The pure-Perl writer is the only one that writes through a tied handle.
skip_all "needs the pure-Perl writer" unless Atomic::Pipe->BACKEND eq 'PP';
skip_all "GNU/Hurd writes with send(), which a tied handle does not support" if $^O eq 'gnu';

package Short {
    our @wrote;
    sub TIEHANDLE { bless {}, shift }
    sub WRITE { my ($self, $buf, $len) = @_; my $n = @wrote ? $len : 3; push @wrote => $n; $n }
    sub FILENO { 99 }
}

my $fh = gensym;
tie *$fh, 'Short';
my $p = bless({wh => $fh}, 'Atomic::Pipe');

like(dies { $p->write_burst("hello world") }, qr/partial write: 3 of 11 bytes/, "the partial write croaks");
ok(!$p->pending_output, "the frame is not left queued");
ok(lives { $p->flush }, "flush() has nothing to send");
is(\@Short::wrote, [3], "nothing was written after the fragment");

done_testing;

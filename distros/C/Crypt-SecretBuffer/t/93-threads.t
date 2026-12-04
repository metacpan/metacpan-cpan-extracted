use FindBin;
use lib "$FindBin::Bin/lib";
use Config;
BEGIN {
   unless ($Config{useithreads} && eval { require threads; 1 }) {
      print "1..0 # SKIP perl lacks ithreads\n";
      exit 0;
   }
}
use threads;
use Test2AndUtils;
use Crypt::SecretBuffer qw( secret );

# Regression: a SecretBuffer cloned into a new thread lost its link to its Perl object,
# so creating a Span from it in the thread crashed.
subtest span_in_thread => sub {
   my $buf= secret("thread secret");
   my $ret= threads->create(sub {
      my $span= $buf->span(7);
      return $span->buf->memcmp($buf) == 0 && $span->memcmp("secret") == 0? 'ok' : 'fail';
   })->join;
   is( $ret, 'ok', 'Span of cloned buffer refers to the cloned buffer' );
   is( $buf->memcmp("thread secret"), 0, 'original buffer intact' );
};

# Regression: the charset cached on a regex was shared by both threads, and freed twice.
subtest charset_in_thread => sub {
   my $re= qr/[a-z]/;
   my $buf= secret("123abc");
   is( [ $buf->scan($re) ], [ 3, 1 ], 'charset cached in parent' );
   my $ret= threads->create(sub { join ',', $buf->scan($re) })->join;
   is( $ret, '3,1', 'charset usable in thread' );
   is( [ $buf->scan($re) ], [ 3, 1 ], 'charset still usable in parent' );
};

done_testing;

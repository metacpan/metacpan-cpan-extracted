use FindBin;
use lib "$FindBin::Bin/lib";
use Test2AndUtils;
use Crypt::SecretBuffer qw(secret);

subtest 'write_async to pipe' => sub {
    my ($r,$w) = pipe_with_data();
    my $buf = Crypt::SecretBuffer->new('async test');
    my $res = $buf->write_async($w);
    my $len = length('async test');
    if (ref $res) {
        my ($wrote,$err) = $res->wait(5);
        is($wrote,$len,'async wrote all');
        is($err,0,'no error');
    } else {
        is($res,$len,'write completed immediately');
    }
    close $w; local $/; my $got=<$r>; is($got,'async test','pipe got data'); close $r;
};

# Regression: when the write couldn't complete immediately, the background thread hung,
# wrote zeroes instead of the secret, and erased the source buffer.
subtest 'write_async larger than pipe buffer' => sub {
   my $data= join '', map chr(65 + $_ % 26), 0 .. 256*1024-1;
   my $buf= secret($data);
   pipe(my $r, my $w) or die "pipe: $!";
   binmode $r;
   local $SIG{ALRM}= sub { die "timeout\n" };
   alarm 30;
   my $res= $buf->write_async($w);
   close $w; # the background thread has its own handle
   ok( ref $res, 'got AsyncResult (write did not complete immediately)' );
   is( $buf->memcmp($data), 0, 'source buffer intact' );
   my $got= '';
   while (sysread($r, $got, 65536, length $got)) {}
   alarm 0;
   is( length $got, length $data, 'read all bytes' );
   ok( $got eq $data, 'pipe received the secret' );
   is( [ $res->wait(5) ], [ length $data, 0 ], 'wait returns bytes written and no error' );
   is( [ $res->wait(0) ], [ length $data, 0 ], 'wait after completion still returns result' );
};

subtest 'write_async in void context, larger than pipe buffer' => sub {
   my $data= "0123456789ABCDEF" x (16*1024);
   my $buf= secret($data);
   pipe(my $r, my $w) or die "pipe: $!";
   local $SIG{ALRM}= sub { die "timeout\n" };
   alarm 30;
   my @warnings;
   local $SIG{__WARN__}= sub { push @warnings, @_ };
   $buf->write_async($w);
   close $w;
   my $got= '';
   while (sysread($r, $got, 65536, length $got)) {}
   alarm 0;
   ok( $got eq $data, 'pipe received the secret' );
   is( \@warnings, [], 'no warnings' );
};

subtest 'AsyncResult freed while thread still writing' => sub {
   my $data= "x" x (256*1024);
   my $buf= secret($data);
   pipe(my $r, my $w) or die "pipe: $!";
   local $SIG{ALRM}= sub { die "timeout\n" };
   alarm 30;
   my @warnings;
   local $SIG{__WARN__}= sub { push @warnings, @_ };
   my $res= $buf->write_async($w);
   close $w;
   ok( !($res->wait(0)), 'not finished yet' );
   undef $res;
   my $got= '';
   while (sysread($r, $got, 65536, length $got)) {}
   alarm 0;
   is( length $got, length $data, 'thread continued writing' );
   is( \@warnings, [], 'no warnings' );
};

subtest 'write_async with PTY' => sub {
   # Skip tests if IO::Pty is not available
   skip_all("IO::Pty required for TTY tests")
      unless eval { require POSIX; require IO::Pty; IO::Pty->new(); 1 };
    setup_tty_helper(sub{
        my ($send,$recv,$tty)=@_;
        my $buf = Crypt::SecretBuffer->new('pty secret');
        my $res = $buf->write_async($tty);
        $send->(sleep => .1);
        $send->('read_pty');
        my ($act,$data) = $recv->();
        is([$act,$data],[read_pty=>'pty secret'],'data received');
        if (ref $res) { my ($w,$e)=$res->wait(5); is $w,length('pty secret'),'all written'; is $e,0,'no err'; }
    });
};

done_testing;


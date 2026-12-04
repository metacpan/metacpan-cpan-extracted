use FindBin;
use lib "$FindBin::Bin/lib";
use Test2AndUtils;
use Crypt::SecretBuffer qw( secret NONBLOCK );
use IO::Handle;
use File::Temp qw(tempfile);
use Time::HiRes qw( time sleep );

# Test normal file handle reading
subtest 'append_console_line with file' => sub {
   my ($fh, $filename) = tempfile();
   print $fh "test data\nmore test data\nwindows newline\r\nline afterward\r\n";
   seek($fh, 0, 0); # Rewind

   my $buf = secret;
   $buf->{stringify_mask}= undef;

   my $result = $buf->append_console_line($fh);
   is($result, T, 'append_console_line returns true for complete line');

   is("$buf", "test data", 'Buffer contains expected data');
   is($buf->length, 9, 'Buffer length is correct');

   # Test reading another line
   $result = $buf->append_console_line($fh);
   ok($result, 'Second append_console_line returns true');

   is("$buf", "test datamore test data", 'Buffer contains appended data');
   is($buf->length, 23, 'Updated buffer length is correct');

   # Test reading with windows line ending
   $result = $buf->clear->append_console_line($fh);
   ok($result, 'Third append_console_line returns true');

   is("$buf", "windows newline", 'Buffer contains appended data');
   is($buf->length, 15, 'Updated buffer length is correct');

   # Test reading following windows line ending
   $result = $buf->append_console_line($fh);
   ok($result, 'Fourth append_console_line returns true');

   is("$buf", "windows newlineline afterward", 'Buffer contains appended data');
   is($buf->length, 29, 'Updated buffer length is correct');

   # Test EOF condition
   $result = $buf->append_console_line($fh);
   is($result, DF, 'append_console_line returns false on EOF');
};

# Test with an in-memory file handle using a reference to a scalar
subtest 'append_console_line with scalar ref handle' => sub {
   my $data = "password\n";
   open my $fh, '<', \$data or die "Cannot open scalar ref: $!";

   my $buf = Crypt::SecretBuffer->new;
   my $result = $buf->append_console_line($fh);
   ok($result, 'append_console_line returns true with scalar ref handle');

   $buf->{stringify_mask} = undef;
   is("$buf", "password", 'Buffer contains expected password');
   is($buf->length, 8, 'Buffer length matches password length');
};

# Test with empty line
subtest 'append_console_line with empty line' => sub {
   my ($r, $w)= pipe_with_data("\n");
   $w->close;

   my $buf = Crypt::SecretBuffer->new;
   my $result = $buf->append_console_line($r);
   ok($result, 'append_console_line returns true with empty line');
   is($buf->length, 0, 'Buffer length is zero for empty line');
};

# Test with no newline
subtest 'append_console_line with no newline' => sub {
   skip_all "Nonblocking doesn't work on Win32"
      if $^O eq 'MSWin32';

   my ($r, $w)= pipe_with_data("incomplete");
   $r->blocking(0);

   my $buf = Crypt::SecretBuffer->new;
   $buf->{stringify_mask} = undef;

   my $result = $buf->append_console_line($r);
   is($result, undef, 'append_console_line returns undef on nonblocking incomplete line');

   is("$buf", "incomplete", 'Buffer contains partial data');
   is($buf->length, 10, 'Buffer length matches input length');
};

subtest 'parent/child pipe communication' => sub {
   my ($read_fh, $write_fh)= pipe_with_data();
   
   my $pid = fork();
   die "Cannot fork: $!" unless defined $pid;
   
   if ($pid == 0) {
      # Child process
      print $write_fh "secret from child process\n";
      exit(0);
   }
   
   # Parent process
   my $buf = Crypt::SecretBuffer->new();
   my $result = $buf->append_console_line($read_fh);
   
   is($result, T, 'append_console_line returns true when reading from child process pipe');
   is($buf->length, 25, 'buffer contains correct number of characters from child process');
   
   $buf->{stringify_mask} = undef;
   is("$buf", 'secret from child process', 'content from child process is correct');
   
   waitpid($pid, 0);
   close($read_fh);
};

subtest unicode => sub {
   my ($read_fh, $write_fh)= pipe_with_data();

   my $pid = fork();
   die "Cannot fork: $!" unless defined $pid;

   if ($pid == 0) {
      # Child process
      binmode($write_fh, ':encoding(utf-8)');
      print $write_fh "unicode \x{100} \x{1000}\n";
      exit(0);
   }

   # Parent process
   my $buf = Crypt::SecretBuffer->new();
   my $result = $buf->append_console_line($read_fh, utf8 => 1);

   is($result, T, 'append_console_line returns true when reading from child process pipe');
   note 'contents: "'.$buf->unmask_to(\&escape_nonprintable).'"';
   is($buf->span(encoding => 'UTF-8')->cmp("unicode \x{100} \x{1000}"), 0,
      'buffer contains correct utf8 data from child process');
   waitpid($pid, 0);
   close($read_fh);
};

use Socket qw(AF_UNIX SOCK_STREAM PF_UNSPEC );
subtest 'timeout loop' => sub {
   pipe(my $input_r,  my $input_w) or die "Cannot create pipe: $!";
   # Use socketpair for control because it is select()able on Win32
   socketpair(my $parent, my $child, AF_UNIX, SOCK_STREAM, PF_UNSPEC)
      or die "socketpair: $!";
   $_->autoflush(1) for $input_w, $parent, $child;
   
   my $ppid= $$;
   my $pid = fork();
   die "Cannot fork: $!" unless defined $pid;
   if ($pid == 0) {
      # Child process (or thread on Win32)
      $input_w->print("secret ");
      sleep 1;
      $input_w->print("from child process\n");
      # Wait up to 10 seconds for message from main thread
      # that the test is done, else kill parent process.
      my $rfd= '';
      vec($rfd, fileno($child), 1)= 1;
      my $n= select($rfd, undef, undef, 10);
      if ($n <= 0) {
         # timeout.  stop parent from hanging forever.
         note "child killing parent";
         kill TERM => $ppid;
      }
      note "child exits cleanly";
      exit 0;
   }

   # Parent process
   pipe(my $prompt_r, my $prompt_w) or die "Cannot create pipe: $!";
   my $buf = Crypt::SecretBuffer->new();
   my $timeouts= 0;
   my $result;
   my %state;
   while (1) {
      my $start_t= time;
      $!= 0;
      $result = $buf->append_console_line(
         input_fh => $input_r, prompt_fh => $prompt_w,
         prompt => 'password: ',
         timeout => .2, state => \%state
      );
      note sprintf("append_console_line = %s, errno = %s, chars = %d, elapsed %.3f",
         (defined $result? $result : '<undef>'), $!, $buf->length, (time - $start_t));
      last if defined $result or !$!{EINTR};
      ++$timeouts;
   }

   is($result, T, 'append_console_line returns true when reading from child process pipe');
   ok($timeouts > 0, 'more than one timeout');
   is($buf->length, 25, 'buffer contains correct number of characters from child process');
   $prompt_w->close;
   my $prompt_buf= do { local $/; <$prompt_r> };
   is( $prompt_buf, "password: \n", 'prompt got written once' );

   $buf->{stringify_mask} = undef;
   is("$buf", 'secret from child process', 'content from child process is correct');

   # inform child that we can exit cleanly
   note "send done";
   send($parent, "done", 0);
   note "waitpid...\n";
   waitpid($pid, 0) or die "waitpid: $!";
   is( $?, 0, 'child exited cleanly' );
};

# Main test block for TTY functionality
subtest 'TTY functionality' => sub {
   # Skip tests if IO::Pty is not available
   skip_all("IO::Pty required for TTY tests")
      unless eval { require POSIX; require IO::Pty; IO::Pty->new(); 1 };

   # Test 1: Basic TTY input - read until newline
   subtest "input until newline" => sub {
      setup_tty_helper(sub{
         my ($send_msg, $recv_msg, $tty)= @_;
         my $buf= secret();
         $send_msg->(wait_for => ':');
         $send_msg->(type => "password123\n");
         is( $buf->append_console_line($tty, prompt => 'Enter Password: '), T, 'received full line' );
         is( $buf->memcmp("password123"), 0, 'got password' )
            or note 'contents: "'.$buf->unmask_to(\&escape_nonprintable).'"';
         $send_msg->('read_pty');
         is( [ $recv_msg->() ], ['read_pty', "Enter Password: \r\n"], 'Saw prompt, and no echo' );
         # test that echo was restored
         $send_msg->(type => "x\r");
         $send_msg->(sleep => .1);
         $send_msg->('read_pty');
         is( [ $recv_msg->() ], ['read_pty', "x\r\n"], 'Echo resumed' );
         is( $tty->getline, "x\n" );
         # test with char_max
         $buf->clear;
         $send_msg->(wait_for => ':');
         $send_msg->(type => "really-really-long-password\n");
         is( $buf->append_console_line($tty, prompt => 'Enter Password: ', char_max => 20), T, 'received line' );
         is( $buf->memcmp("really-really-long-p"), 0, 'got password' )
            or note 'contents: "'.$buf->unmask_to(\&escape_nonprintable).'"';
         $send_msg->('read_pty');
         is( [ $recv_msg->() ], ['read_pty', "Enter Password: \r\n"], 'Saw prompt, and no echo' );
      });
      done_testing;
   };

   subtest 'char-by-char processing' => sub {
      setup_tty_helper(sub{
         my ($send_msg, $recv_msg, $tty)= @_;
         my $buf= secret("some data already");

         # Read TTY limited to 6 decimal digits
         $send_msg->(wait_for => ': ');
         $send_msg->(type => "0123qwerty\b456");
         is $buf->append_console_line($tty, prompt => 'Enter PIN: ', char_mask => '* ', char_count => 6, char_class => qr/[0-9]/),
            T, 'append_console_line returned true';
         is $buf->memcmp("some data already012456"), 0, 'got expected digits'
            or note 'contents: "'.$buf->unmask_to(\&escape_nonprintable).'"';
         $send_msg->('read_pty');
         is( [ $recv_msg->() ], ['read_pty', "Enter PIN: * * * * \b\b  \b\b* * * \r\n"], 'Saw prompt, and char_mask' );
         # test that echo was restored
         $send_msg->(type => "x\r");
         $send_msg->(sleep => .1);
         $send_msg->('read_pty');
         is( [ $recv_msg->() ], ['read_pty', "x\r\n"], 'Echo resumed' );
         is( $tty->getline, "x\n" );
         # test char_max
         $buf= secret("-");
         $send_msg->(wait_for => ': ');
         $send_msg->(type => "1234567890\n");
         is $buf->append_console_line($tty, prompt => 'Enter PIN: ', char_mask => '*', char_max => 6),
            T, 'append_console_line returned true';
         is $buf->memcmp("-123456"), 0, 'got expected digits'
            or note 'contents: "'.$buf->unmask_to(\&escape_nonprintable).'"';
         $send_msg->('read_pty');
         is( [ $recv_msg->() ], ['read_pty', "Enter PIN: ******\r\n"], 'Saw prompt, and char_mask' );
      });
      done_testing;
   };
};

subtest 'PerlIO buffer interaction' => sub {
   my ($read_fh, $write_fh)= pipe_with_data("line one");
   
   my $buf = Crypt::SecretBuffer->new();
   $buf->{stringify_mask} = undef;

   # Trigger perl's internal I/O buffering by reading less than is available on the pipe
   $read_fh->read(my $temp, 5);  # Read "line ", leave "one" in perls buffer

   # write the rest of the line into the pipe
   $write_fh->print("\nline two\n");

   # The getline function will now read "one" from perl's buffer and then "\n" from a sysread
   is($buf->append_console_line($read_fh), T, 'append_console_line got a line');
   is($buf->length, 3, 'buffer->len');
   is("$buf", 'one', 'first line is correct');
};

subtest 'multiple buffers with append_console_line' => sub {
   my ($read_fh, $write_fh)= pipe_with_data("line1\nline2\nline3\n");
   close($write_fh);
   
   my $buf1 = Crypt::SecretBuffer->new();
   my $buf2 = Crypt::SecretBuffer->new();
   my $buf3 = Crypt::SecretBuffer->new();
   
   my $result1 = $buf1->append_console_line($read_fh);
   my $result2 = $buf2->append_console_line($read_fh);
   my $result3 = $buf3->append_console_line($read_fh);
   
   is($result1, T, 'first buffer got true result');
   is($result2, T, 'second buffer got true result');
   is($result3, T, 'third buffer got true result');
   
   {
      local $buf1->{stringify_mask} = undef;
      local $buf2->{stringify_mask} = undef;
      local $buf3->{stringify_mask} = undef;
      
      is("$buf1", 'line1', 'first buffer got first line');
      is("$buf2", 'line2', 'second buffer got second line');
      is("$buf3", 'line3', 'third buffer got third line');
   }
   
   # Try reading when no more lines (should be EOF)
   my $buf4 = Crypt::SecretBuffer->new();
   my $result4 = $buf4->append_console_line($read_fh);
   
   is($result4, DF, 'reading when no more lines returns "EOF"');
   is($buf4->length, 0, 'buffer is empty when EOF reached');
   
   close($read_fh);
};

# Regression: re-enabling line_input on POSIX also disabled ISIG, so ^C stopped working
subtest 'ConsoleState line_input preserves ISIG' => sub {
   skip_all("POSIX termios not used on Win32") if $^O eq 'MSWin32';
   skip_all("IO::Pty required for TTY tests")
      unless eval { require POSIX; require IO::Pty; IO::Pty->new(); 1 };
   my $pty= IO::Pty->new;
   my $tty= $pty->slave;
   my $isig= sub {
      my $t= POSIX::Termios->new;
      $t->getattr(fileno $tty) or die "getattr: $!";
      $t->getlflag & POSIX::ISIG();
   };
   ok( $isig->(), 'ISIG initially enabled' );
   my $st= Crypt::SecretBuffer::ConsoleState->new(handle => $tty, line_input => 0, auto_restore => 1);
   ok( !$st->line_input, 'line_input disabled' );
   ok( $isig->(), 'ISIG enabled with line_input off' );
   $st->line_input(1);
   ok( $st->line_input, 'line_input re-enabled' );
   ok( $isig->(), 'ISIG still enabled' );
};

done_testing;

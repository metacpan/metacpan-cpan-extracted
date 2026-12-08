use Test2::V0;
use Socket ':all';
use File::Temp;
use IO::SocketAlarm 'get_fd_table_str';

my $have_proc_fd= -d '/proc/self/fd';

my $f= File::Temp->new;
socket my $s, AF_INET, SOCK_STREAM, 0;
my $file_fd= fileno($f);
my $sock_fd= fileno($s);

ok( my $table= get_fd_table_str, 'get_fd_table_str' );
note $table;
like( $table, qr/^ *$file_fd: $f$/m,    'includes known file' )
   if $have_proc_fd;
like( $table, qr/^ *$sock_fd: inet \[0\.0\.0\.0\]:0$/m, 'includes known socket' );
like( $table, qr/\}\n\Z/, 'ends with }\\n' );

# Regression: the first open descriptor following a closed one was omitted
subtest fd_after_closed => sub {
   open(my $f1, q{<}, $0) or die;
   open(my $f2, q{<}, $0) or die;
   open(my $f3, q{<}, $0) or die;
   my ($n1, $n2, $n3)= map fileno($_), $f1, $f2, $f3;
   skip_all "file descriptors not allocated sequentially"
      unless $n2 == $n1+1 && $n3 == $n2+1;
   close $f1;
   my $table= get_fd_table_str($n3+1);
   like( $table, qr/^ *$n1: \(closed\)$/m, "fd $n1 closed" );
   like( $table, qr/^ *$n2: /m, "fd $n2 listed after closed fd" );
   like( $table, qr/^ *$n3: /m, "fd $n3 listed" );
};

# Regression: output longer than the initial buffer was truncated
subtest long_table => sub {
   my @handles= map { open(my $fh, q{<}, $0) or die; $fh } 1..150;
   my $max= fileno($handles[-1]);
   my $table= get_fd_table_str($max+1);
   like( $table, qr/^ *$max: .*\n\}\n\Z/m, "last fd listed, and ends with }" );
   my @lines= split /\n/, $table;
   ok( @lines > 150, "one line per open handle" );
};

# Regression: peer name was truncated to the length of the local name
subtest unix_peername => sub {
   my $dir= File::Temp->newdir;
   my $path= "$dir/test.sock";
   socket(my $listen, AF_UNIX, SOCK_STREAM, 0) or die "socket: $!";
   bind($listen, pack_sockaddr_un($path)) or die "bind: $!";
   listen($listen, 1) or die "listen: $!";
   socket(my $client, AF_UNIX, SOCK_STREAM, 0) or die "socket: $!";
   connect($client, pack_sockaddr_un($path)) or die "connect: $!";
   my $fd= fileno $client;
   my $table= get_fd_table_str($fd+1);
   like( $table, qr/^ *$fd: unix \[\] -> unix \[\Q$path\E\]$/m, "unnamed client socket shows peer path" );
};

done_testing;
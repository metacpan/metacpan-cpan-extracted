use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use Socket qw(AF_UNIX SOCK_STREAM);
use PXDE::Service::Endpoint qw(socket_path acquire_lock peer_uid);
my $dir = tempdir(CLEANUP => 1);
chmod 0700, $dir or die $!;
my $path = socket_path($dir);
is $path, "$dir/pxde-service.sock", 'socket path';
chmod 0755, $dir or die $!;
ok !eval { socket_path($dir); 1 }, 'reject public directory';
chmod 0700, $dir or die $!;
symlink $dir, "$dir/link" or die $!;
ok !eval { socket_path("$dir/link"); 1 }, 'reject symlink directory';
ok !eval { socket_path('relative'); 1 }, 'reject relative directory';
socketpair(my $a, my $b, AF_UNIX, SOCK_STREAM, 0) or die $!;
is peer_uid($a), $<, 'kernel peer identity';
if (!$< || !$>) {
    ok !eval { acquire_lock($path); 1 }, 'refuse root';
} else {
    my $lock = acquire_lock($path);
    ok !eval { acquire_lock($path); 1 }, 'second lock fails';
    close $lock;
    open my $f, '>', $path or die $!;
    close $f;
    ok !eval { acquire_lock($path); 1 }, 'refuse regular file';
    ok -f $path, 'regular file preserved';
    unlink $path or die $!;
    symlink "$dir/missing", $path or die $!;
    ok !eval { acquire_lock($path); 1 }, 'refuse socket symlink';
    ok -l $path, 'symlink preserved';
    unlink $path or die $!;
    unlink "$path.lock" or die $!;
    symlink "$dir/missing", "$path.lock" or die $!;
    ok !eval { acquire_lock($path); 1 }, 'refuse lock symlink';
    ok -l "$path.lock", 'lock symlink preserved';
}
done_testing;

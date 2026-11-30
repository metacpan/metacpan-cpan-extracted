use v5.40;
use Test2::V0;
use File::Temp qw[tempdir];
use blib;
use Game::PhysicsFS qw[:all];
#
my $dir = tempdir( CLEANUP => 1 );
open my $fh, '>:raw', "$dir/hello.txt" or die $!;
print {$fh} 'hello physfs';
CORE::close($fh);
#
ok init($0), 'init';
ok isInit(), 'isInit';
#
my %version;
getLinkedVersion( \%version );
ok exists $version{major}, 'getLinkedVersion fills version information';
#
subtest '/assets' => sub {
    ok mount( $dir, '/assets', 1 ),                  'mount';
    ok setWriteDir($dir),                            'setWriteDir';
    ok Game::PhysicsFS::exists('/assets/hello.txt'), 'exists';
    is ReadFile('/assets/hello.txt'), 'hello physfs', 'ReadFile';
    is EnumerateFiles('/assets'),     ['hello.txt'],  'EnumerateFiles';
};
#
subtest '/assets/hello.txt' => sub {
    my $stat = GetStat('/assets/hello.txt');
    is $stat->{filesize},     12,                   'GetStat filesize';
    is 0 + $stat->{filetype}, 0 + FILETYPE_REGULAR, 'GetStat filetype';
};
#
subtest '/new.txt' => sub {
    ok WriteFile( '/new.txt', 'written' ), 'WriteFile';
    is ReadFile('/assets/new.txt'), 'written', 'WriteFile round-trip';
};
#
subtest errors => sub {
    setErrorCode(ERR_NOT_FOUND);
    is 0 + getLastErrorCode(), 0 + ERR_NOT_FOUND, 'setErrorCode';
    setErrorCode(ERR_NOT_FOUND);    # getLastErrorCode() clears the error state
    like GetError(), qr/not found/i, 'GetError is readable';
    setErrorCode(ERR_OK);
};
#
ok deinit(), 'deinit';
#
done_testing;

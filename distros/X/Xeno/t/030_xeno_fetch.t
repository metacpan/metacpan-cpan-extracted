use v5.40;
use Archive::Tar      ();
use Digest::SHA       qw[sha256_hex];
use File::Spec        ();
use File::Temp        qw[tempdir];
use IO::Compress::Zip qw[zip];
use Test2::V1 -ipP;
use blib;
use Xeno::Fetch;
use Xeno::Util qw[ensure_dir write_bytes read_bytes];
#
subtest 'Defaults, XENO_CACHE, SHA-256, and offline mode' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    {
        local $ENV{XENO_CACHE}   = $tmp;
        local $ENV{XENO_OFFLINE} = 1;
        my $f = Xeno::Fetch->new;
        isa_ok $f, 'Xeno::Fetch';
        is $f->download_dir, File::Spec->catdir( $tmp, 'downloads' ), 'download_dir honors XENO_CACHE';
        like dies { $f->fetch('https://example.invalid/pkg.tar.gz') }, qr[offline mode]i, 'remote fetch blocked in offline mode';
    }
    my $f      = Xeno::Fetch->new( download_dir => File::Spec->catdir( $tmp, 'dl' ) );
    my $sample = File::Spec->catfile( $tmp, 'sample.txt' );
    write_bytes $sample, "hello xeno\n";
    my $want = sha256_hex "hello xeno\n";
    is $f->sha256_file($sample), $want, 'sha256_file computes expected digest';
    ok $f->verify_sha256( $sample, uc("  $want  ") ), 'verify_sha256 ignores case and whitespace';
    like dies { $f->verify_sha256( $sample, '0' x 64 ) },                    qr[SHA-256 mismatch], 'mismatch dies';
    like dies { $f->sha256_file( File::Spec->catfile( $tmp, 'missing' ) ) }, qr[does not exist],   'missing file dies';
};
subtest 'Local file / file:// URI / mocked HTTP downloads' => sub {
    my $tmp    = tempdir( CLEANUP => 1 );
    my $dl_dir = File::Spec->catdir( $tmp, 'dl' );
    my $f      = Xeno::Fetch->new( download_dir => $dl_dir, offline => true );

    # file:// URI with spaces
    my $src_dir = File::Spec->catdir( $tmp, 'my sources' );
    my $src     = File::Spec->catfile( $src_dir, 'libfoo-1.0.tar.gz' );
    write_bytes $src, 'fake-tar-bytes';
    my $sha = sha256_hex('fake-tar-bytes');
    ( my $uri_path = File::Spec->rel2abs($src) ) =~ s{\\}{/}g;
    $uri_path =~ s/ /%20/g;
    my $uri    = $uri_path =~ m[\A/] ? "file://$uri_path" : "file:///$uri_path";
    my $cached = $f->fetch( "$uri?ignored=1", sha256 => $sha );
    ok -f $cached, 'file:// URI fetched into download_dir even in offline mode';
    my $short = substr( $sha, 0, 12 );
    like $cached, qr[\Q$short-libfoo-1.0.tar.gz\E\z], 'filename prefixed with 12-char sha256';
    is read_bytes($cached), 'fake-tar-bytes', 'contents copied accurately';

    # Mock HTTP client
    my $calls = 0;
    my $mock  = bless {}, 'MockHTTP::Client';
    {
        no warnings 'once';
        *MockHTTP::Client::mirror = sub ( $self, $url, $dest ) {
            $calls++;
            if ( $url =~ /fail/ ) {
                write_bytes $dest, 'corrupt';
                return { success => 0, status => 404, reason => 'Not Found' };
            }
            write_bytes $dest, 'http-payload';
            return { success => 1, status => 200 };
        };
    }
    my $http_fetcher = Xeno::Fetch->new( download_dir => $dl_dir, http_client => $mock );
    my $http_sha     = sha256_hex('http-payload');
    my $p1           = $http_fetcher->fetch( 'https://example.org/bar.zip', sha256 => $http_sha );
    is $calls,          1,              'mock HTTP client invoked once';
    is read_bytes($p1), 'http-payload', 'HTTP payload saved';

    # Cache hit skips HTTP call
    $http_fetcher->fetch( 'https://example.org/bar.zip', sha256 => $http_sha );
    is $calls, 1, 'cached file with valid sha256 skips re-download';

    # Failed download cleans up temp file
    my $fail_dest = File::Spec->catfile( $tmp, 'fail.zip' );
    like dies { $http_fetcher->download( 'https://example.org/fail.zip', $fail_dest ) }, qr[HTTP 404], 'HTTP failure dies';
    ok !-e $fail_dest, 'failed download leaves no partial destination file';
};
subtest 'Safe .tar.gz and .zip extraction (strip_components & Slip guards)' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    my $f   = Xeno::Fetch->new( download_dir => File::Spec->catdir( $tmp, 'dl' ) );
    subtest 'Valid .tar.gz with strip_components' => sub {
        my $tgz = File::Spec->catfile( $tmp, 'pkg-1.0.tar.gz' );
        my $tar = Archive::Tar->new;
        $tar->add_data( 'pkg-1.0/include/foo.h', "#define FOO 1\n" );
        $tar->add_data( 'pkg-1.0/README.md',     "readme\n" );
        $tar->write( $tgz, Archive::Tar::COMPRESS_GZIP() );
        my $tar_out = File::Spec->catdir( $tmp, 'tar_out' );
        $f->extract( $tgz, $tar_out, strip_components => 1 );
        is read_bytes( File::Spec->catfile( $tar_out, 'include', 'foo.h' ) ), "#define FOO 1\n", 'tar.gz extracted with strip_components => 1';
    };
    subtest 'TarSlip traversal guard' => sub {
        my $evil_tgz = File::Spec->catfile( $tmp, 'evil.tar.gz' );
        my $evil_tar = Archive::Tar->new;
        $evil_tar->add_data( '../../escape.txt', 'nope' );
        $evil_tar->write( $evil_tgz, Archive::Tar::COMPRESS_GZIP() );
        like dies { $f->extract( $evil_tgz, File::Spec->catdir( $tmp, 'evil_tar_out' ) ) }, qr[Unsafe path traversal], 'TarSlip traversal blocked';
    };
    subtest 'Valid .zip via fetch_and_extract' => sub {
        my $zip_src = File::Spec->catfile( $tmp, 'libzip-2.0.zip' );
        my $z       = IO::Compress::Zip->new( $zip_src, Name => 'libzip-2.0/src/main.c' );
        $z->print("int main(){return 0;}\n");
        $z->newStream( Name => 'libzip-2.0/empty/' );
        $z->close;
        ( my $zuri = File::Spec->rel2abs($zip_src) ) =~ s{\\}{/}g;
        $zuri = $zuri =~ m{\A/} ? "file://$zuri" : "file:///$zuri";
        my $zip_out = File::Spec->catdir( $tmp, 'zip_out' );
        $f->fetch_and_extract( $zuri, $zip_out, sha256 => sha256_hex( read_bytes($zip_src) ), strip_components => 1 );
        is read_bytes( File::Spec->catfile( $zip_out, 'src', 'main.c' ) ), "int main(){return 0;}\n", 'zip fetched, verified, and extracted';
        ok -d File::Spec->catdir( $zip_out, 'empty' ), 'zip directory entry created';
    };
    subtest 'ZipSlip traversal guard' => sub {
        my $evil_zip = File::Spec->catfile( $tmp, 'evil.zip' );
        my $bad_data = 'nope';
        zip \$bad_data => $evil_zip, Name => '../escape.txt';
        like dies { $f->extract( $evil_zip, File::Spec->catdir( $tmp, 'evil_zip_out' ) ) }, qr[Unsafe path traversal], 'ZipSlip traversal blocked';
    };
    subtest 'Unknown archive extension' => sub {
        my $unk = File::Spec->catfile( $tmp, 'file.unknown' );
        write_bytes $unk, 'x';
        like dies { $f->extract( $unk, $tmp ) }, qr[Cannot determine archive format], 'unknown format dies';
    }
};
subtest 'Git URL detection and local checkout_git' => sub {
    my $tmp = tempdir( CLEANUP => 1 );
    my $f   = Xeno::Fetch->new( download_dir => File::Spec->catdir( $tmp, 'dl' ) );
    is $f->is_git_url('https://github.com/libsdl-org/SDL.git'), T(), 'https .git URL detected';
    is $f->is_git_url('git+https://example.org/repo'),          T(), 'git+https URL detected';
    is $f->is_git_url('git@github.com:libsdl-org/SDL.git'),     T(), 'SSH git@ URL detected';
    is $f->is_git_url('https://example.org/SDL.tar.gz'),        F(), 'tarball URL is not git';
SKIP: {
        skip 'git binary not installed on PATH', 3 unless defined $f->git_bin;
        my $origin = File::Spec->catdir( $tmp, 'origin_repo' );
        ensure_dir($origin);
        $f->run_git( $origin, 'init',   '--quiet' );
        $f->run_git( $origin, 'config', 'core.autocrlf', 'false' );
        $f->run_git( $origin, 'config', 'user.name',     'Xeno Test' );
        $f->run_git( $origin, 'config', 'user.email',    'test@xeno.invalid' );
        write_bytes File::Spec->catfile( $origin, 'hello.txt' ), "v1\n";
        $f->run_git( $origin, 'add',    'hello.txt' );
        $f->run_git( $origin, 'commit', '--quiet', '-m', 'init' );
        $f->run_git( $origin, 'tag',    'v1.0.0' );
        my $tag_sha = $f->git_head_commit($origin);
        write_bytes File::Spec->catfile( $origin, 'hello.txt' ), "v2\n";
        $f->run_git( $origin, 'commit', '--quiet', '-am', 'second' );

        # Checkout by tag
        my $dest_tag = File::Spec->catdir( $tmp, 'co_tag' );
        my $got_tag  = $f->checkout_git( $origin, $dest_tag, tag => 'v1.0.0' );
        is $got_tag,                                                    $tag_sha, 'checkout_git by tag checked out exact commit';
        is read_bytes( File::Spec->catfile( $dest_tag, 'hello.txt' ) ), "v1\n",   'tag file contents match';

        # Checkout by raw commit SHA (exercises init + fetch + FETCH_HEAD fallback)
        my $dest_sha = File::Spec->catdir( $tmp, 'co_sha' );
        my $got_sha  = $f->checkout_git( $origin, $dest_sha, commit => $tag_sha );
        is $got_sha, $tag_sha, 'checkout_git by commit SHA succeeded';
    }
};
subtest 'Fetch extract excludes glob filtering' => sub {
    my $tmp  = tempdir( CLEANUP => 1 );
    my $tgz  = File::Spec->catfile( $tmp, 'src.tar.gz' );
    my $dest = File::Spec->catdir( $tmp, 'out' );
    my $tar  = Archive::Tar->new;
    $tar->add_data( 'proj-1.0/include/foo.h',   "#pragma once\n" );
    $tar->add_data( 'proj-1.0/test/huge.c',     "int t;\n" );
    $tar->add_data( 'proj-1.0/docs/readme.txt', "hi\n" );
    $tar->add_data( 'proj-1.0/bin/debug.pdb',   "PDB" );
    $tar->write( $tgz, Archive::Tar::COMPRESS_GZIP() );
    my $fetch = Xeno::Fetch->new( download_dir => File::Spec->catdir( $tmp, 'dl' ) );
    $fetch->extract( $tgz, $dest, strip_components => 1, excludes => [ '*/test/*', 'docs', '*.pdb' ] );
    ok -f File::Spec->catfile( $dest,  'include', 'foo.h' ),      'non-excluded header extracted';
    ok !-e File::Spec->catfile( $dest, 'test',    'huge.c' ),     '*/test/* excluded';
    ok !-e File::Spec->catfile( $dest, 'docs',    'readme.txt' ), 'docs directory excluded';
    ok !-e File::Spec->catfile( $dest, 'bin',     'debug.pdb' ),  '*.pdb excluded';
};
#
done_testing;

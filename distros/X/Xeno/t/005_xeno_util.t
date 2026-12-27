use v5.40;
use File::Spec ();
use File::Temp qw[tempdir];
use Test2::V1 -ipP;
use blib;
use Xeno::Util qw[:all];
#
subtest 'OS & list/flag helpers' => sub {
    is is_windows_os('MSWin32'), T(), 'MSWin32 is windows';
    is is_windows_os('Windows'), T(), 'Windows is windows';
    is is_windows_os('win64'),   T(), 'win64 is windows';
    is is_windows_os('linux'),   F(), 'linux is not windows';
    is is_windows_os('darwin'),  F(), 'darwin is not windows';
    #
    is [ dedup_first( undef, '', 'a', 'b', 'a', 'c', '' ) ], [ 'a', 'b', 'c' ], 'dedup_first drops undef/empty and keeps first occurrence';
    is [ dedup_last( undef, 'a', 'b', 'a', 'c', '' ) ],      [ 'b', 'a', 'c' ], 'dedup_last drops undef/empty and keeps last occurrence';
    #
    is quote_flag('-O2'),            '-O2',               'simple flag unquoted';
    is quote_flag('/I C:\\Program'), '"/I C:\\Program"',  'spaces trigger quoting';
    is quote_flag('-DFOO="bar"'),    '"-DFOO=\\"bar\\""', 'embedded quotes escaped';
    is quote_flag(undef),            '',                  'undef returns empty string';
};
subtest 'Directory helpers' => sub {
    my $tmp    = tempdir( CLEANUP => 1 );
    my $nested = File::Spec->catdir( $tmp, 'a', 'b', 'c' );
    #
    is ensure_dir($nested), $nested, 'ensure_dir returns created directory';
    ok -d $nested, 'nested directory created';

    # Existing regular file should fail
    my $file = File::Spec->catfile( $tmp, 'regular.txt' );
    write_bytes( $file, "hi" );
    like dies { ensure_dir($file) }, qr[not a directory], 'ensure_dir dies when path is a file';
    like dies { ensure_dir('   ') }, qr[non-empty],       'ensure_dir dies on blank path';
    #
    my $child = File::Spec->catfile( $tmp, 'p1', 'p2', 'data.bin' );
    ensure_parent_dir($child);
    ok -d File::Spec->catdir( $tmp, 'p1', 'p2' ), 'ensure_parent_dir created parent directory';
};
subtest 'Atomic binary and UTF-8 text I/O' => sub {
    my $tmp = tempdir( CLEANUP => 1 );

    # Binary round-trip (including null bytes and arbitrary octets)
    my $bin_path = File::Spec->catfile( $tmp, 'sub', 'blob.bin' );
    my $payload  = "\x00\x01\xFE\xFFhello";
    write_bytes( $bin_path, $payload );
    is read_bytes($bin_path), $payload, 'raw bytes preserved intact';

    # Overwrite atomically
    write_bytes( $bin_path, 'updated' );
    is read_bytes($bin_path), 'updated', 'atomic overwrite succeeds';
    ok !-e "$bin_path.tmp.$$.1", 'no leftover temp files';

    # UTF-8 text round-trip
    my $txt_path = File::Spec->catfile( $tmp, 'utf8.txt' );
    my $unicode  = "xmake ✔ ── 🚀\n";
    write_text( $txt_path, $unicode );
    is read_text($txt_path), $unicode, 'UTF-8 text preserved intact';
    #
    like dies { read_bytes( File::Spec->catfile( $tmp, 'missing.bin' ) ) }, qr[Failed to open], 'read_bytes dies on missing file';
};
subtest 'JSON codec and file serialization' => sub {
    my $tmp       = tempdir( CLEANUP => 1 );
    my $json_path = File::Spec->catfile( $tmp, 'cfg', 'receipt.json' );
    #
    my $data = { z_flag => false, a_flag => true, label => 'héllo ✔', nums => [ 1, 2, 3 ] };
    #
    write_json( $json_path, $data );
    my $raw = read_bytes($json_path);
    like $raw, qr[\n  "a_flag" : true,], 'write_json uses pretty formatting, canonical key order, and core bools';
    #
    my $decoded = read_json($json_path);
    is $decoded, $data, 'read_json round-trips UTF-8 data and booleans';
    #
    my $compact = encode_json($data);
    unlike( $compact, qr/\n/, 'encode_json defaults to compact output' );
    is decode_json($compact), $data, 'decode_json round-trips compact JSON';
    #
    like dies { decode_json('  ') }, qr[non-empty], 'decode_json rejects blank input';
    ok dies { decode_json('{bad json') }, 'decode_json dies on invalid JSON';
};
#
done_testing;

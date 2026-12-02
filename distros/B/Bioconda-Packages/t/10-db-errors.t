use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use JSON::PP;
use Bioconda::Packages::DB;

# Error paths and format handling for the storage layer.

my $dir = tempdir(CLEANUP => 1);

my $good = {
    meta     => { db_version => '2026.11.1' },
    packages => { foo => { name => 'foo', current_version => '1.0',
                           is_removed => JSON::PP::false } },
};

# --- plain .json is pretty-printed and round-trips ------------------------
my $json = File::Spec->catfile($dir, 'db.json');
Bioconda::Packages::DB->save($json, $good);
my $raw = do { open my $fh, '<', $json or die $!; local $/; <$fh> };
like($raw, qr/\n/, 'plain .json output is pretty-printed (multi-line)');
my $back = Bioconda::Packages::DB->load($json);
is($back->{packages}{foo}{current_version}, '1.0', 'plain json round-trips');

# --- .gz is written compact, detected by extension and by magic bytes -----
my $gz = File::Spec->catfile($dir, 'db.json.gz');
Bioconda::Packages::DB->save($gz, $good);
{
    open my $fh, '<:raw', $gz or die $!;
    read $fh, my $magic, 2;
    close $fh;
    is($magic, "\x1f\x8b", '.gz output has gzip magic bytes');
}
is(Bioconda::Packages::DB->load($gz)->{packages}{foo}{name}, 'foo',
   'gzipped db round-trips');

# A gzip file WITHOUT the .gz extension is still loaded via magic-byte sniff.
my $gz_noext = File::Spec->catfile($dir, 'packed.db');
{
    require IO::Compress::Gzip;
    my $payload = JSON::PP->new->utf8->encode($good);
    IO::Compress::Gzip::gzip(\$payload => $gz_noext)
        or die "gzip: $IO::Compress::Gzip::GzipError";
}
is(Bioconda::Packages::DB->load($gz_noext)->{packages}{foo}{name}, 'foo',
   'gzip without .gz extension detected by magic bytes');

# --- load() rejects malformed input ---------------------------------------
my $notjson = File::Spec->catfile($dir, 'bad.json');
{ open my $fh, '>', $notjson or die $!; print {$fh} "this is not json"; close $fh }
eval { Bioconda::Packages::DB->load($notjson) };
like($@, qr/not valid JSON/, 'load() dies on invalid JSON');

my $nopkgs = File::Spec->catfile($dir, 'nopkgs.json');
{ open my $fh, '>', $nopkgs or die $!; print {$fh} '{"meta":{}}'; close $fh }
eval { Bioconda::Packages::DB->load($nopkgs) };
like($@, qr/no 'packages' section/, 'load() dies when the packages section is absent');

eval { Bioconda::Packages::DB->load(undef) };
like($@, qr/No database path/, 'load() dies without a path');

# --- locate_db precedence -------------------------------------------------
is(Bioconda::Packages::DB->locate_db('/explicit/path.json'),
   '/explicit/path.json', 'explicit path wins');

{
    local $ENV{BIOCONDA_PACKAGES_DB} = '/from/env.json';
    is(Bioconda::Packages::DB->locate_db, '/from/env.json',
       'BIOCONDA_PACKAGES_DB is honoured when no explicit path is given');
    is(Bioconda::Packages::DB->locate_db('/explicit.json'), '/explicit.json',
       'explicit path still beats the environment variable');
}

# --- save() dies without a path -------------------------------------------
eval { Bioconda::Packages::DB->save(undef, $good) };
like($@, qr/No database path/, 'save() dies without a path');

done_testing;

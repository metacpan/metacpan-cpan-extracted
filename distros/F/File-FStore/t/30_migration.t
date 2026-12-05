#!/usr/bin/perl -w 

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 16;
use File::Temp;
use File::Spec;

use constant {
    TEST_STRING     => 'Hello World!',
    TEST_CONTENTISE => 'dc4dd92e-da6e-584b-ad70-7a3193b72ebb',
};

my %_export_prefix = (
    json => '{',
    valuefile => '!!ValueFile ',
    bundle => '!<arch>',
);

use_ok('File::FStore');

my $tempdir = File::Temp->newdir;
my $path = File::Spec->catdir($tempdir->dirname, 'store');

# Only create
my $store = eval { File::FStore->create(path => $path) };
isa_ok($store, 'File::FStore');

my $migration = $store->migration;
isa_ok($migration, 'File::FStore::Migration');

$migration->upgrade;
pass('Still alive');

{
    my $adder = $migration->new_adder;
    isa_ok($adder, 'File::FStore::Adder');

    $adder->write_in(data => TEST_STRING);

    my $file = $adder->insert;
    isa_ok($file, 'File::FStore::File');
    is(scalar(eval {$file->contentise}), TEST_CONTENTISE, 'Content ISE matching reported content ISE');
}

foreach my $format (qw(json valuefile bundle)) {
    my $prefix = $_export_prefix{$format};
    my $data = '';
    open(my $fh, '>', \$data);
    $migration->export_data($fh, format => $format);
    ok(length($data) > 0, 'Export as '.$format);
    is(substr($data, 0, length($prefix)), $prefix, 'Prefix match for '.$format);
}

{
    my $data = '';
    my $fh;

    open($fh, '>', \$data);
    $migration->export_data($fh, format => 'json');
    open($fh, '<', \$data);
    $migration->import_data($fh, format => 'json');
    pass('Still alive');
}

{
    my $data_path = File::Spec->catdir($tempdir->dirname, 'data');
    my $file_path = File::Spec->catfile($tempdir->dirname, 'data', 'test');

    mkdir($data_path);
    open(my $fh, '>', $file_path) or die $!;
    $fh->print('test');
    close($fh);

    $migration->insert_directory($data_path);
    pass('Still alive');

    my $file = $store->query(ise => '25de03c8-f3d1-5115-9d7c-f7bd905b6197');

    isa_ok($file, 'File::FStore::File');
}

$store->close;

exit 0;

#!/usr/bin/perl
use strict;
use warnings;
use FindBin ();
use lib "$FindBin::RealBin/../../../lib";
use Digest::SHA qw(sha256_hex);
use JSON::PP qw(decode_json);
use PETSGI;
use PETSGI::Page qw(page text menu go back);
use PETSGI::Target::X16 ();

my $program_root = $ENV{PETSGI_CATALOG_ROOT} // "$FindBin::RealBin/../../../catalog-programs";
my $manifest = $ENV{PETSGI_CATALOG_MANIFEST} // "$FindBin::RealBin/../../../server/x16/apps/catalog/catalog.json";
open my $file, '<:raw', $manifest or die "open $manifest: $!\n";
my $sections = decode_json(do { local $/; <$file> });
close $file or die "close $manifest: $!\n";

my %pages = (
    minimum_loader => 3,
    hello => sub { page { text 'PETSGI CATALOG NEEDS X16 LOADER 3'; } },
);
my @root_choices;
my %page_ids = map { $_ => 1 } qw(minimum_loader hello menu);
for my $section (@$sections) {
    my ($id, $title) = @{$section}{qw(id title)};
    die "duplicate catalog section: $id\n" if $page_ids{$id}++;
    die "too many catalog sections\n" if @root_choices >= 18;
    push @root_choices, 1 + @root_choices / 2 => [$section->{label}, go(page => $id)];
    my @choices;
    my $key = 0;
    for my $program (@{$section->{programs}}) {
        my ($page_id, $label, $path, $launch, $sha) = @{$program}{qw(id title file launch sha256)};
        die "invalid catalog file path: $path\n"
            unless $path =~ m{\A[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*[.]prg\z}i;
        die "invalid launch type: $launch\n" unless $launch eq 'basic' || $launch eq 'basic-stub';
        die "duplicate catalog page: $page_id\n" if $page_ids{$page_id}++;
        die "too many programs in catalog section: $id\n" if $key >= 9;
        push @choices, ++$key => [$label, go(page => $page_id)];
        $pages{$page_id} = sub {
            my $bytes = eval { PETSGI::Target::X16::prg_file("$program_root/$path") };
            if ($bytes && (!defined $sha || sha256_hex($$bytes) eq $sha)) {
                return $launch eq 'basic-stub' ? { basic_stub => $bytes } : $bytes;
            }
            return page {
                text "$label IS UNAVAILABLE";
                menu('B' => ['BACK', back(page => $id)]);
            };
        };
    }
    $pages{$id} = sub {
        page {
            text $title;
            menu(@choices, 'B' => ['BACK', back(page => 'menu')]);
        };
    };
}
$pages{menu} = sub {
    page {
        text 'PETSGI PROGRAM CATALOG';
        menu(@root_choices, 'Q' => ['QUIT']);
    };
};
PETSGI->run_x16_pages(%pages);

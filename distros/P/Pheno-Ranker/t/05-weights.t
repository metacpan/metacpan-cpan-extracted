#!/usr/bin/env perl
use strict;
use warnings;
use lib qw(./lib ../lib t/lib);
use File::Temp qw(tempdir);
use JSON::XS qw(decode_json);
use Path::Tiny qw(path);
use Test::More;
use Test::Exception;
use Test::PhenoRanker qw(fixture);
use Pheno::Ranker;

# Define specific error scenarios and their expected messages
my %expected_errors = (
    '1' => 'Expected integer - got string',
    '2' => 'String not allowed - phenotypicFeatures;NCIT:C2985.featureType.id.NCIT:C2985'
);

# Iterate over the defined errors and test that Pheno::Ranker dies as expected
for my $error_code (sort keys %expected_errors) {
    my $ranker = Pheno::Ranker->new(
        {
            reference_files => [ fixture('individuals.json') ],
            weights_file    => fixture("weights_err$error_code.yaml"),
        }
    );
    # Test that Pheno::Ranker throws an exception with the expected message
    # NB: Not testing the actual error message itself. Only testing that it dies
    dies_ok { $ranker->run } "Pheno::Ranker dies with the expected error for scenario $error_code: $expected_errors{$error_code}";
}

subtest 'weights affect scores, not the number of shared variables' => sub {
    my $dir = path( tempdir( CLEANUP => 1 ) );
    $dir->child('config.yaml')->spew_raw(<<'YAML');
format: JSON
primary_key: id
allowed_terms: [id, group, kind, ignored, extra]
YAML
    $dir->child('reference.json')->spew_raw(<<'JSON');
[
  {"id":"A", "group":"x", "kind":"a", "ignored":"z"},
  {"id":"B", "group":"y", "kind":"b"},
  {"id":"C", "ignored":"z"}
]
JSON
    $dir->child('weights.yaml')->spew_raw("group: 5\nkind: 2\nignored: 0\n");
    my $target = $dir->child('target.json');
    $target->spew_raw('{"id":"T","group":"x","kind":"b","ignored":"z","extra":"unseen"}');
    my %input = (
        reference_files => [ "$dir/reference.json" ],
        target_file     => "$target",
        config_file     => "$dir/config.yaml",
        weights_file    => "$dir/weights.yaml",
        exclude_terms   => ['id'],
    );
    my $run = sub {
        Pheno::Ranker->new({
            %input,
            out_file        => "$dir/rank.txt",
            align           => "$dir/align",
            export          => "$dir/export",
        })->run;
        return decode_json( $dir->child('export.alignment_hash.json')->slurp_raw );
    };

    my $rows = $run->();
    is $rows->{A}{hamming_distance}, 4, 'two different kinds each contribute weight 2';
    cmp_ok abs( $rows->{A}{jaccard_similarity} - 5 / 9 ), '<', 1e-10,
      'Jaccard uses weighted intersection and union';
    for my $id (qw(A B)) {
        my $row = $rows->{$id};
        is_deeply [ @$row{qw(reference_vars target_vars intersect)} ], [2, 3, 1],
          "$id: count each shared variable once and retain the target-only variable";
        cmp_ok abs( $row->{intersect_rate} - 100 / 3 ), '<', 1e-10, "$id: one of three target variables";
        is $row->{completeness}, 50, "$id: one of two reference variables";
    }
    is $rows->{C}{completeness}, 0, 'no nonzero reference variables';
    my @lines = $dir->child('rank.txt')->lines;
    like $lines[1], qr/\tA\tT\t.*\t\s*2\t\s*3\t\s*1\t\s*33\.33\t\s*50\.00\s*\z/,
      'ranking table agrees with alignment export';

    {
        no warnings 'redefine';
        local *Pheno::Ranker::Compare::Rank::create_alignment =
          sub { die "Unexpected alignment formatting" };
        local *Pheno::Ranker::Compare::Rank::guess_label =
          sub { die "Unexpected alignment label lookup" };
        Pheno::Ranker->new({
            %input,
            out_file => "$dir/rank-only.txt",
            export   => "$dir/rank-only",
        })->run;
        is $dir->child('rank-only.txt')->slurp_raw, $dir->child('rank.txt')->slurp_raw,
          'weighted ranking and statistics are identical without alignment formatting';
        is $dir->child('rank-only.glob_hash.json')->slurp_raw,
          $dir->child('export.glob_hash.json')->slurp_raw,
          'patient export preserves the same JSON weight types without an alignment';
    }

    $target->spew_raw('{"id":"T","ignored":"z"}');
    my $empty = $run->()->{A};
    is_deeply [ @$empty{qw(target_vars intersect intersect_rate)} ], [0, 0, 0],
      'no nonzero target variables';
};

done_testing;

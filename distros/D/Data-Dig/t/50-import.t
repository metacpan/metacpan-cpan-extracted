use strict;
use warnings;

# What use Data::Dig imports, under which names, and what it refuses (#38)

use Test::More tests => 3;

use Carp qw(confess);
use FindBin ();

use Data::Dig ();

use lib "$FindBin::Bin/lib";
use Local::TestData;

# Each case imports at run time, into a package of its own, through
# Exporter::Tiny's into option: what use Data::Dig LIST does at compile time
my $case_number = 0;

subtest 'use Data::Dig LIST imports' => sub {
    my @cases = (
        {   import_list       => [],
            expected_imported => [],
            why               => 'nothing is exported by default',
        },
        {   import_list       => [qw(dig)],
            expected_imported => [qw(dig)],
            why               => 'a function asked for by name',
        },
        {   import_list       => [qw(dig dig_m)],
            expected_imported => [qw(dig dig_m)],
            why               => 'both asked for by name',
        },
        {   import_list       => [qw(:all)],
            expected_imported => [qw(dig dig_m)],
            why               => ':all asks for both',
        },
        {   import_list       => [ dig => { -as => 'dig_into' } ],
            expected_imported => [qw(dig_into)],
            why               => '-as renames, for a dig that clashes with a sub of your own',
        },
    );

    plan tests => scalar @cases;

    # Every name a case may import
    my @names = qw(dig dig_m dig_into);

    my $test_data = Local::TestData->new;

    for my $case (@cases) {
        my $import_list       = delete $case->{import_list};
        my $expected_imported = delete $case->{expected_imported};
        my $why               = delete $case->{why};

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        # Before importing, which fills -as's hash with Exporter::Tiny's defaults
        my $use_line = format_use_line( $test_data, $import_list );

        my $package = 'Local::ImportTarget' . ++$case_number;

        Data::Dig->import( { into => $package }, @$import_list );

        my @imported = grep { $package->can($_) } @names;

        my $formatted_imported = @$expected_imported ? join( ', ', @$expected_imported ) : 'nothing';
        my $test_name          = "$use_line imports $formatted_imported: $why";
        is_deeply( \@imported, $expected_imported, $test_name );
    }
};

subtest 'use Data::Dig LIST throws' => sub {
    my @cases = (
        {   import_list        => [qw(:al)],
            expected_exception => 'Unrecognized import tag: al',
            why                => 'a misspelled tag would otherwise import nothing',
        },
        {   import_list        => [qw(-al)],
            expected_exception => 'Unrecognized import tag: al',
            why                => 'Exporter::Tiny takes -name as a tag too',
        },
        {   import_list        => [qw(dog)],
            expected_exception => q{Could not find sub 'dog' exported by Data::Dig},
            why                => 'a name that is not exported',
        },
    );

    plan tests => 2 * @cases;

    my $test_data = Local::TestData->new;

    for my $case (@cases) {
        my $import_list        = delete $case->{import_list};
        my $expected_exception = delete $case->{expected_exception};
        my $why                = delete $case->{why};

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $package = 'Local::ImportTarget' . ++$case_number;

        my $lived = eval {
            Data::Dig->import( { into => $package }, @$import_list );
            1;
        };
        my $error = $@;

        my $use_line = format_use_line( $test_data, $import_list );

        my $dies_test_name = "$use_line dies: $why";
        ok( !$lived, $dies_test_name );

        # The first line: a confess goes on with a stack trace
        my ($message) = split /\n/, $error;

        my $says_why_test_name = qq{$use_line says "$expected_exception": $why};
        like( $message, qr/\A \Q$expected_exception\E [ ] at [ ] /x, $says_why_test_name );
    }
};

subtest 'a function imported under another name digs' => sub {
    plan tests => 1;

    my $package = 'Local::ImportTarget' . ++$case_number;

    Data::Dig->import( { into => $package }, dig => { -as => 'dig_into' } );

    my $test_data = Local::TestData->new;

    my $dig_into          = $package->can('dig_into');
    my $order             = { customer => { city => 'Oakland' } };
    my @steps             = qw(customer city);
    my $expected_returned = 'Oakland';

    my $returned = $dig_into->( $order, @steps );

    my $formatted_call     = $test_data->format_call( 'dig_into', $order, @steps );
    my $formatted_expected = $test_data->format_value($expected_returned);
    my $test_name          = "$formatted_call returns $formatted_expected: it is dig";
    is( $returned, $expected_returned, $test_name );
};

# The use line a case stands for. An empty list is use Data::Dig;, which
# imports the defaults, not use Data::Dig (), which skips import
sub format_use_line {
    my ( $test_data, $import_list ) = @_;

    my $use_line = @$import_list ? 'use Data::Dig ' . $test_data->format_list(@$import_list) : 'use Data::Dig';

    return $use_line;
}

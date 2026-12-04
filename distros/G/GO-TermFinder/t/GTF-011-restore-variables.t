
#!/usr/bin/perl

use strict;
use warnings;

use Test::More tests => 12;
use GO::TermFinder;

# Regression test for GTF-011:
# __restoreVariables must iterate over the keys of
# the saved hash, not over its keys and values.

# Case 1: Ordinary scalar values.

{
    my $object = bless {
        correctionMethod   => 'simulation',
        shouldCalculateFDR => 0,
        unrelated          => 'preserve me'
    }, 'GO::TermFinder';

    my $saved = {
        correctionMethod   => 'bonferroni',
        shouldCalculateFDR => 1
    };

    $object->__restoreVariables($saved);

    is(
        $object->{correctionMethod},
        'bonferroni',
        'Correction method restored'
    );

    is(
        $object->{shouldCalculateFDR},
        1,
        'FDR setting restored'
    );

    is(
        $object->{unrelated},
        'preserve me',
        'Unrelated attribute preserved'
    );

    ok(
        !exists $object->{bonferroni},
        'Scalar string value does not become a key'
    );

    ok(
        !exists $object->{1},
        'Numeric value does not become a key'
    );

    is_deeply(
        [sort keys %{$object}],
        [sort qw(
            correctionMethod
            shouldCalculateFDR
            unrelated
        )],
        'No unintended attributes created'
    );
}

# Case 2: References to arrays and hashes.

{
    my $array = [qw(DBID1 DBID2)];
    my $hash  = { DBID1 => 'GENE1' };

    my $object = bless {
        databaseIds       => [],
        databaseId2Name   => {}
    }, 'GO::TermFinder';

    my $saved = {
        databaseIds       => $array,
        databaseId2Name   => $hash
    };

    $object->__restoreVariables($saved);

    is(
        $object->{databaseIds},
        $array,
        'Original array reference restored'
    );

    is(
        $object->{databaseId2Name},
        $hash,
        'Original hash reference restored'
    );

    ok(
        !exists $object->{"$array"},
        'Array reference does not become a key'
    );

    ok(
        !exists $object->{"$hash"},
        'Hash reference does not become a key'
    );
}

# Case 3: A saved value matches the name of an
# unrelated, legitimate object attribute.

{
    my $object = bless {
        setting   => 'old value',
        unrelated => 'important data'
    }, 'GO::TermFinder';

    my $saved = {
        setting => 'unrelated'
    };

    $object->__restoreVariables($saved);

    is(
        $object->{setting},
        'unrelated',
        'Saved setting restored'
    );

    is(
        $object->{unrelated},
        'important data',
        'Existing attribute is not overwritten'
    );
}

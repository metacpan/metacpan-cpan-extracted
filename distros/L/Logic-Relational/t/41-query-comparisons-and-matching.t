#!/usr/bin/env perl

use v5.38;
use feature 'try';
no warnings 'experimental::try';

use lib ('../lib', 'lib');
use JSON::PP ();
use Test2::V0 '!call';

use Logic::Relational::Syntax;

logic ClinicKB {
    description 'Clinic Test KB for Comparisons, Matching, and Visibility';
    program_version '1.0.0';

    predicate staff => (
        doc  => 'Staff member with role, department, and years of experience',
        args => ['name', 'role', 'dept', 'years'],
    );

    predicate symptom => (
        doc  => 'Point code and textbook symptom label',
        args => ['code', 'label'],
    );

    predicate internal_cache => (
        doc     => 'Internal helper table',
        args    => ['key'],
        private => 1,
    );

    predicate needs_region => (
        doc             => 'Requires region (arg 1) to be ground',
        args            => ['point', 'region'],
        ground_required => [1],
    );

    facts {
        staff('Alice',   'doctor', 'ICU',       12);
        staff('Bob',     'doctor', 'ICU',       5);
        staff('Charlie', 'nurse',  'ICU',       8);
        staff('Diana',   'nurse',  'Emergency', 15);
        staff('Fiona',   'doctor', 'ICU',       12);

        symptom('BL23', 'Low Back Pain');
        symptom('BL27', 'Lower Back Pain');
        symptom('BL40', 'Acute Low Back Pain (L4-L5)');
        symptom('ST36', 'Gastric Pain');

        internal_cache('k1');
    }

    rule needs_region($pt, $reg) {
        symptom($pt, $reg);
    }
}

subtest 'Inequality (!=) and lexicographical ordering (<) in self-joins' => sub {
    my $res = ClinicKB->query_data(
        {
            goals => [
                { pred => 'staff', args => ['$a', 'doctor', 'ICU', '$_'] },
                { pred => 'staff', args => ['$b', 'doctor', 'ICU', '$_'] },
                { op   => '!=',    args => ['$a', '$b'] },
            ],
            select => ['$a', '$b'],
        }
    );

    ok($res->{ok}, 'Self-join with != succeeded');
    is($res->{count}, 6, '3 ICU doctors produce 6 ordered distinct pairs (no self-pairs)');
    my @self_pairs = grep {$_->{a} eq $_->{b}} @{ $res->{results} };
    is(scalar(@self_pairs), 0, 'Zero self-pairs returned');

    # Using < gives canonical unordered pairs
    my $res_lt = ClinicKB->query_data(
        {
            goals => [
                { pred => 'staff', args => ['$a', 'doctor', 'ICU', '$_'] },
                { pred => 'staff', args => ['$b', 'doctor', 'ICU', '$_'] },
                { op   => '<',     args => ['$a', '$b'] },
            ],
            select => ['$a', '$b'],
        }
    );
    ok($res_lt->{ok}, 'Self-join with string < succeeded');
    is(
        $res_lt->{results},
        [
            { a => 'Alice', b => 'Bob' },
            { a => 'Alice', b => 'Fiona' },
            { a => 'Bob',   b => 'Fiona' },
        ],
        'Exactly 3 canonical pairs returned'
    );
};

subtest 'Numeric ordering comparisons (<, <=, >, >=)' => sub {
    my $r_gt = ClinicKB->query_data(
        {
            goals => [
                { pred => 'staff', args => ['$name', '$_', '$_', '$yrs'] },
                { op   => '>',     args => ['$yrs',  10] },
            ],
            select => ['$name'],
        }
    );
    ok($r_gt->{ok}, '> query succeeded');
    is(
        [sort map {$_->{name}} @{ $r_gt->{results} }],
        ['Alice', 'Diana', 'Fiona'],
        'Found staff with > 10 years'
    );

    my $r_range = ClinicKB->query_data(
        {
            goals => [
                { pred => 'staff', args => ['$name', '$_', '$_', '$yrs'] },
                { op   => '>=',    args => ['$yrs',  5] },
                { op   => '<=',    args => ['$yrs',  10] },
            ],
            select => ['$name'],
        }
    );
    ok($r_range->{ok}, 'Range >= and <= query succeeded');
    is(
        [sort map {$_->{name}} @{ $r_range->{results} }],
        ['Bob', 'Charlie'],
        'Found staff with 5 <= years <= 10'
    );
};

subtest 'Equality (=) unification and comparison' => sub {
    my $res = ClinicKB->query_data(
        {
            goals => [
                { pred => 'staff', args => ['$name', '$role', '$_', '$yrs'] },
                { op   => '=',     args => ['$yrs',  12] },
                { op   => '=',     args => ['$tag',  '$role'] },
            ],
            select => ['$name', '$tag'],
        }
    );

    ok($res->{ok}, '= unification query succeeded');
    is(
        $res->{results},
        [{ name => 'Alice', tag => 'doctor' }, { name => 'Fiona', tag => 'doctor' },],
        'Matched years=12 and bound $tag from $role'
    );
};

subtest 'Case-insensitive substring matching (contains) and wildcard matching (ilike)' => sub {
    my $r_contains = ClinicKB->query_data(
        {
            goals => [
                { pred => 'symptom',  args => ['$code',  '$label'] },
                { op   => 'contains', args => ['$label', 'back pain'] },
            ],
            select => ['$code'],
        }
    );
    ok($r_contains->{ok}, 'contains query succeeded');
    is(
        [sort map {$_->{code}} @{ $r_contains->{results} }],
        ['BL23', 'BL27', 'BL40'],
        'contains matched Low Back Pain, Lower Back Pain, and Acute Low Back Pain (L4-L5)'
    );

    my $r_ilike = ClinicKB->query_data(
        {
            goals => [
                { pred => 'symptom', args => ['$code',  '$label'] },
                { op   => 'ilike',   args => ['$label', 'low%back pain'] },
            ],
            select => ['$code'],
        }
    );
    ok($r_ilike->{ok}, 'ilike query succeeded');
    is(
        [sort map {$_->{code}} @{ $r_ilike->{results} }],
        ['BL23', 'BL27'],
        'ilike matched Low Back Pain and Lower Back Pain (not Acute...)'
    );

    # Regex metacharacters in ilike pattern are safely escaped
    my $r_meta = ClinicKB->query_data(
        {
            goals => [
                { pred => 'symptom', args => ['$code',  '$label'] },
                { op   => 'ilike',   args => ['$label', '%(l4-l_)'] },
            ],
            select => ['$code'],
        }
    );
    ok($r_meta->{ok}, 'ilike with parentheses and _ wildcard succeeded');
    is($r_meta->{results}, [{ code => 'BL40' }], 'Matched literal (L4-L5) safely');
};

subtest 'Automatic goal reordering for op goals listed before positive goals' => sub {
    my $res = ClinicKB->query_data(
        {
            goals => [
                { op   => 'contains', args => ['$label', 'gastric'] },
                { pred => 'symptom',  args => ['$code',  '$label'] },
            ],
            select => ['$code'],
        }
    );

    ok($res->{ok}, 'Planner reordered positive goal before contains op');
    is($res->{results}, [{ code => 'ST36' }], 'Found ST36');
    like($res->{audit}{planned_goals}[0], qr/\Asymptom\(/x,          'symptom scheduled first');
    like($res->{audit}{planned_goals}[1], qr/\A\$label\s+contains/x, 'contains scheduled second');
};

subtest 'Validation and safety errors for op goals and named ground_required' => sub {
    my $r_unbound = ClinicKB->query_data(
        {
            goals  => [{ op => '!=', args => ['$x', '$y'] }],
            select => ['$x'],
        }
    );
    is($r_unbound->{ok},         0,                      'Unbound != rejected');
    is($r_unbound->{error_code}, 'UNBOUND_REQUIRED_ARG', 'UNBOUND_REQUIRED_ARG code');
    like($r_unbound->{error}, qr/Operator\s+'!='\s+requires\s+bound/x, 'Clear operator error');

    my $r_bad_op = ClinicKB->query_data(
        {
            goals => [{ op => 'regex', args => ['a', 'b'] }],
        }
    );
    is($r_bad_op->{ok},         0,              'Unsupported operator rejected');
    is($r_bad_op->{error_code}, 'INVALID_SPEC', 'INVALID_SPEC code');

    my $r_bad_arity = ClinicKB->query_data(
        {
            goals => [{ op => '<', args => [1] }],
        }
    );
    is($r_bad_arity->{ok},         0,                'Operator arity != 2 rejected');
    is($r_bad_arity->{error_code}, 'ARITY_MISMATCH', 'ARITY_MISMATCH code');

    my $r_named_req = ClinicKB->query_data(
        {
            goals  => [{ pred => 'needs_region', args => ['$p', '$r'] }],
            select => ['$p'],
        }
    );
    is($r_named_req->{ok},         0,                      'Unbound ground_required rejected');
    is($r_named_req->{error_code}, 'UNBOUND_REQUIRED_ARG', 'UNBOUND_REQUIRED_ARG code');
    like($r_named_req->{error}, qr/1\s+\('region'\)/x,
        'Error message includes declared argument name alongside index');
};

subtest 'Private predicate visibility metadata (private => 1)' => sub {
    my $desc_public = ClinicKB->describe(include_stdlib => 0);
    my %pub_names   = map {$_->{name} => 1} @{ $desc_public->{predicates} };
    ok(!$pub_names{internal_cache}, 'private => 1 predicate hidden from describe() by default');
    ok($pub_names{staff},           'Public predicates remain visible');

    my $desc_all = ClinicKB->describe(include_stdlib => 0, include_private => 1);
    my ($priv_p) =
        grep {$_->{name} eq 'internal_cache'} @{ $desc_all->{predicates} };
    ok(defined $priv_p, 'include_private => 1 reveals private predicate');
    is($priv_p->{private}, JSON::PP::true(), 'private flag is JSON true');

    # Private predicates remain queryable internally via query_data
    my $q_priv = ClinicKB->query_data(
        {
            goals  => [{ pred => 'internal_cache', args => ['$k'] }],
            select => ['$k'],
        }
    );
    ok($q_priv->{ok}, 'Internal query_data can still query private predicate');
    is($q_priv->{results}, [{ k => 'k1' }], 'Returned internal_cache row');
};

done_testing;

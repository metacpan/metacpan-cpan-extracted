use strict;
use warnings;
use Test::More;

BEGIN { $ENV{PERL_JSON_BACKEND} ||= "JSON::backportPP"; }

use JSON -support_by_pp;

# options are still applied
is to_json({b => 1, a => [1]}, {canonical => 1}),
    '{"a":[1],"b":1}', 'to_json applies options';
is_deeply from_json('[1,]', {relaxed => 1}), [1], 'from_json applies options';
is_deeply from_json(q{['a']}, {allow_singlequote => 1}), ['a'],
    'JSON::PP-only options are accepted';
like to_json([1], {pretty => 1}), qr/\n/, 'pretty is accepted';
is_deeply scalar from_json('{"a":1}', {filter_json_object => sub { [2] }}), [2],
    'filter_json_object is accepted';

SKIP: {
    skip 'backend has no allow_dupkeys', 1
        unless JSON->backend->can('get_allow_dupkeys');
    is_deeply from_json('{"a":1,"a":2}', {allow_dupkeys => 1}), {a => 2},
        'backend-specific options with a getter are accepted';
}

# anything else is refused
for my $name ('No::such::func', "JSON'true", 'new', 'encode', 'decode',
              'decode_prefix', 'incr_parse', 'get_utf8', 'can', 'DESTROY',
              '_check_option', 'Utf8', "utf8\n", 'no_such_option', '') {
    (my $label = $name) =~ s/\n/\\n/;
    eval { to_json({}, {$name => 42}) };
    like $@, qr/^'\Q$name\E' is not an option of to_json at \Q${\ __FILE__}\E line \d+/,
        "to_json refuses '$label'";
    eval { from_json('{}', {$name => 42}) };
    like $@, qr/^'\Q$name\E' is not an option of from_json at /,
        "from_json refuses '$label'";
}

# the same applies to property() as a setter
{
    my $json = JSON->new;
    is $json->property(canonical => 1), $json, 'property sets an option';
    ok $json->get_canonical, 'and the option is set';
    for my $name ('No::such::func', 'decode', 'no_such_option') {
        eval { $json->property($name => 42) };
        like $@, qr/^'\Q$name\E' is not an option of property at /,
            "property refuses '$name'";
    }

    # and as a getter, a qualified name returns nothing
    for my $name ('no::such', "no'such") {
        ok !defined $json->property($name), "property('$name') returns nothing";
    }
    is $json->property('canonical'), 1, 'valid getters still work';
}

# callbacks given by name are refused
{
    eval { from_json('{"a":1}', {filter_json_object => 'Some::func'}) };
    like $@, qr/value of 'filter_json_object' for from_json must be a code reference/,
        'filter_json_object refuses a sub name';
    eval { JSON->new->property(filter_json_object => 'Some::func') };
    like $@, qr/for property must be a code reference/, 'so does property()';

    eval { to_json({b => 1, a => 2}, {sort_by => 'Some::func'}) };
    like $@, qr/value of 'sort_by' for to_json must be/, 'sort_by refuses a qualified name';
    eval { to_json({b => 1, a => 2}, {sort_by => "Some'func"}) };
    like $@, qr/value of 'sort_by'/, "and the old ' separator";

    # what stays allowed
    is_deeply scalar from_json('{"a":1}', {filter_json_object => sub { [2] }}), [2], 'code refs work';
    is_deeply from_json('{"a":1}', {filter_json_object => undef}), {a => 1}, 'undef clears';
    my $blessed = bless sub { 2 }, 'My::Callback';
    eval { JSON->new->property(filter_json_object => $blessed) };
    is $@, '', 'blessed code refs are accepted';
    eval { to_json({b => 1, a => 2}, {sort_by => bless sub { $JSON::PP::a cmp $JSON::PP::b }, 'My::Sorter'}) };
    is $@, '', 'for sort_by too';
    eval { from_json('{"a":1}', {filter_json_object => bless({}, 'CODE')}) };
    like $@, qr/must be a code reference/, 'an object merely blessed into CODE is not';
    is to_json({b => 1, a => 2}, {sort_by => 1}), '{"a":2,"b":1}', 'sort_by 1';
    is to_json({b => 1, a => 2}, {sort_by => sub { $JSON::PP::b cmp $JSON::PP::a }}),
        '{"b":1,"a":2}', 'sort_by code ref';
    *JSON::PP::by_key_desc = sub { $JSON::PP::b cmp $JSON::PP::a };
    is to_json({b => 1, a => 2}, {sort_by => 'by_key_desc'}), '{"b":1,"a":2}',
        'sort_by with an unqualified name (documented JSON::PP feature)';
}

done_testing;

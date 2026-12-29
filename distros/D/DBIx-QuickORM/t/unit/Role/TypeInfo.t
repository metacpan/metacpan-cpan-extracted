# Test origin: AI
use Test2::V0;

use DBIx::QuickORM::Dialect;
use DBIx::QuickORM::Type::UUID;

# Appended entries are process-wide, so each subtest has classes that no other test uses.
{

    package TI::Dialect;
    use parent -norequire, 'DBIx::QuickORM::Dialect::MySQL';
    BEGIN { require DBIx::QuickORM::Dialect::MySQL }

    package TI::Dialect::Child;
    use parent -norequire, 'TI::Dialect';

    package TI::UUID;
    use parent -norequire, 'DBIx::QuickORM::Type::UUID';

    package TI::UUID::Child;
    use parent -norequire, 'TI::UUID';

    # The dialect's own map gains the type at version 9.
    package TI::Versioned;
    use parent -norequire, 'DBIx::QuickORM::Dialect::MySQL';

    sub db_type_map {
        my $self = shift;
        my $map  = $self->SUPER::db_type_map;
        $map->{common_map}->{widget} = 'widget' if $self->server_version >= 9;
        return $map;
    }
}

subtest dialect => sub {
    TI::Dialect->append_type_info(common_map => {text_uuid => 'varchar(36)', uuid => 'nope'}, db_types => {widget => {category => 'other', affinity => 'string'}});
    my $info = TI::Dialect->new(server_version => 1)->type_info;
    is($info->{common_map}->{text_uuid},        'varchar(36)', "An added common name is in the map");
    is($info->{common_map}->{uuid},             'binary(16)',  "The dialect's own entry wins");
    is($info->{db_types}->{widget}->{category}, 'other',       "An added column type is there too");

    is(TI::Dialect::Child->new(server_version => 1)->type_info->{common_map}->{text_uuid}, 'varchar(36)', "A subclass gets what was added to its parent");
    is(DBIx::QuickORM::Dialect->for_name('mysql')->type_info->{common_map}->{text_uuid},   undef,         "and the parent does not get what was added to a subclass");

    TI::Dialect::Child->append_type_info(common_map => {text_uuid => 'char(36)'});
    is(TI::Dialect::Child->new(server_version => 1)->type_info->{common_map}->{text_uuid}, 'char(36)',    "The nearest class wins");
    is(TI::Dialect->new(server_version => 1)->type_info->{common_map}->{text_uuid},        'varchar(36)', "and its parent keeps its own");

    is(TI::Dialect->new(server_version => 1)->db_type_map->{common_map}->{text_uuid}, undef, "db_type_map() has only the dialect's own entries");
};

subtest versions => sub {
    TI::Versioned->append_type_info(common_map => {widget => 'mine'});
    is(TI::Versioned->new(server_version => 8)->type_info->{common_map}->{widget}, 'mine',   "An added entry fills in what this version of the dialect lacks");
    is(TI::Versioned->new(server_version => 9)->type_info->{common_map}->{widget}, 'widget', "and the dialect's own wins once it has one");

    my $dialect = TI::Versioned->new(server_version => 8);
    ref_is($dialect->type_info, $dialect->type_info, "A dialect object keeps its map");
    TI::Versioned->append_type_info(common_map => {late => 'x'});
    is($dialect->type_info->{common_map}->{late}, 'x', "until something is added");
};

subtest type => sub {
    TI::UUID->append_type_info(claims => ['guid'], dialects => {mysql => 'char(36)'});
    my $info = TI::UUID->type_info;
    is([@{$info->{claims}}[0, -1]], ['uuid', 'guid'],      "Added claims go after the type's own");
    is($info->{dialects},           {mysql => 'char(36)'}, "An added dialect entry is there");
    is(TI::UUID::Child->type_info->{dialects}            // {}, {}, "A subclass does not get what was added to its parent");
    is(DBIx::QuickORM::Type::UUID->type_info->{dialects} // {}, {}, "nor does the parent");
    is(scalar(@{TI::UUID->type_info->{claims}}), scalar(@{$info->{claims}}), "Reading the map again adds nothing");
};

subtest conflicts => sub {
    my $line = __LINE__ + 1;
    TI::Dialect->append_type_info(common_map => {color => 'varchar(9)'});
    ok(lives { TI::Dialect->append_type_info(common_map => {color => 'varchar(9)'}) }, "Adding the same entry twice is fine");
    like(
        dies { TI::Dialect->append_type_info(common_map => {other => 'text', color => 'char(9)'}) },
        qr/^append_type_info\(\) got a different value for 'color' in 'common_map' of TI::Dialect than the one added at \Q${\__FILE__}\E line $line at/,
        "Another value croaks, and names where the first one came from"
    );
    is(TI::Dialect->new(server_version => 1)->type_info->{common_map}->{other}, undef, "A refused call adds nothing");

    like(dies { TI::Dialect->append_type_info(kinds => {}) },                qr/unknown section 'kinds'\. TI::Dialect has: common_map, db_types/, "An unknown section croaks");
    like(dies { TI::Dialect->append_type_info(common_map => []) },           qr/needs a hashref for 'common_map'/,                                "and so does the wrong container");
    like(dies { TI::UUID->append_type_info(claims => 'guid') },              qr/needs an arrayref for 'claims'/,                                  "for a type too");
    like(dies { TI::Dialect->append_type_info(common_map => {x => undef}) }, qr/got no value for 'x' in 'common_map'/,                            "and so does undef");
    like(dies { TI::Dialect->new(server_version => 1)->append_type_info },   qr/is a class method/,                                               "It is a class method");
};

subtest shared_map => sub {
    {

        package TI::Shared;
        use Role::Tiny::With qw/with/;
        sub inflate { $_[1] }
        sub deflate { $_[1] }
        with 'DBIx::QuickORM::Role::Type';
        our $MAP = {claims => ['inet']};
        sub db_type_map { $MAP }
    }
    TI::Shared->append_type_info(claims => ['cidr'], dialects => {sqlite => 'text'});
    TI::Shared->type_info for 1 .. 2;
    is(TI::Shared->type_info,   {claims => ['inet', 'cidr'], dialects => {sqlite => 'text'}}, "The added entries");
    is(TI::Shared->db_type_map, {claims => ['inet']},                                         "A map that the class returns every time is not changed");
};

done_testing;

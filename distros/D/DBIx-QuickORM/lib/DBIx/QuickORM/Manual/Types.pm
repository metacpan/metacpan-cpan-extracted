package DBIx::QuickORM::Manual::Types;
use strict;
use warnings;

our $VERSION = '0.000042';

=pod

=encoding UTF-8

=head1 NAME

DBIx::QuickORM::Manual::Types - Writing a type: inflate, deflate, caching, keys, and registering it.

=head1 DESCRIPTION

This manual shows how to write a type. A type is a class that consumes
L<DBIx::QuickORM::Role::Type> and converts a field's stored value to the
Perl value your code uses (C<inflate()>) and back (C<deflate()>). L<DBIx::QuickORM::Role::Type> has every
method's signature.

See L<DBIx::QuickORM::Manual::DocSchema> for the schema this project's
documentation uses.

=head1 A SMALL TYPE

This type stores text in lower case:

=for highlighter language=perl

    package My::Type::LowerCase;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub inflate { my ($class, $raw)   = @_; $raw }         # from the database
    sub deflate { my ($class, $value) = @_; lc $value }    # to the database

    sub is_inflated { 1 }    # call deflate() for plain strings too

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials => \%credentials,
        types       => {users => {email => '+My::Type::LowerCase'}},
    );

    my $ann   = $orm->insert(users => {name => 'Ann', email => 'Ann@Example.com'});
    my $email = $ann->field('email');    # 'ann@example.com'

The C<types> option sets the type of one field, and C<+> marks a full class
name. L</"REGISTERING TYPES"> shows how to use a type for every field of a
kind.

=head1 A VALUE OBJECT

This type inflates an email address to a read-only object:

    package My::Email;
    use Hash::Util qw/lock_hashref/;
    use overload '""' => sub { $_[0]->address }, fallback => 1;

    sub new {
        my ($class, $address) = @_;
        my ($user, $domain) = split /@/, lc $address;
        return lock_hashref(bless {user => $user, domain => $domain}, $class);
    }

    sub user    { $_[0]->{user} }
    sub domain  { $_[0]->{domain} }
    sub address { "$_[0]->{user}\@$_[0]->{domain}" }

    package My::Type::Email;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    # takes every text field named email
    sub db_type_map {
        return {
            db_types => ['text'],
            patterns => [qr/^email\z/],
        };
    }

    sub inflate { my ($class, $raw,   $field, $conn) = @_; My::Email->new($raw) }
    sub deflate { my ($class, $value, $field, $conn) = @_; ref($value) ? $value->address : lc $value }

    sub is_inflated { 1 }    # deflate plain addresses too, so they are stored in lower case

    sub inflated_is_immutable_for_cache { 1 }    # read-only: every read can share one object

    package main;

    my $orm = DBIx::QuickORM->new(
        credentials     => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        append_autotype => ['+My::Type::Email'],
    );

    my $ann    = $orm->insert(users => {name => 'Ann', email => 'Ann@Example.com'});
    my $email  = $ann->field('email');        # a My::Email
    my $domain = $email->domain;              # 'example.com'
    my $stored = $ann->raw_field('email');    # 'ann@example.com'

    use DBIx::QuickORM::Value qw/inflated/;

    my $none  = $orm->handle('users')->where({email => 'Ann@Example.com'})->count;              # 0: sent as given, Email does not deflate query values
    my $found = $orm->handle('users')->where({email => inflated('Ann@Example.com')})->count;    # 1: deflated first

B<NOTES:>

=over 4

=item 1.

The arguments of C<inflate()> and C<deflate()> are the value, the field's record (L<DBIx::QuickORM::Map/FIELD RECORDS>), and the connection, for C<< $conn->dialect >> and C<< $conn->time_zone >>.

=item 2.

C<inflate()> and C<deflate()> are not called for a NULL value.

=item 3.

The ORM always deflates a reference. It deflates a plain value only when C<is_inflated()> returns true (L<DBIx::QuickORM::Manual::Values/DEFLATION>).

=item 4.

Values given to C<where()> are sent as given, unless C<deflate_in_queries()> returns true. Mark a value with C<inflated()> to deflate it anyway.

=back

=head1 A MUTABLE VALUE

This type inflates flat preferences to a hashref that your code can change:

    package My::Type::Prefs;
    use JSON::PP ();
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub db_type_map { return {claims => ['json', 'jsonb']} }    # takes every json and jsonb field

    sub inflate { my ($class, $raw,   $field, $conn) = @_; JSON::PP::decode_json($raw) }
    sub deflate { my ($class, $value, $field, $conn) = @_; ref($value) ? JSON::PP::encode_json($value) : $value }

    # flat values: a shallow copy is enough, and cheaper than the default deep copy
    sub clone_inflated { my ($class, $value) = @_; return {%$value} }

    package main;

    my $prefs_orm = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        types       => {users => {prefs => '+My::Type::Prefs'}},    # this one field
    );

    my $bob   = $prefs_orm->insert(users => {name => 'Bob', prefs => {theme => 'dark'}});
    my $prefs = $bob->field('prefs');    # a copy
    $prefs->{theme} = 'light';           # changes the copy only
    my $theme = $bob->field('prefs')->{theme};    # 'dark'
    $bob->update({prefs => $prefs});              # write the change back

B<NOTES:>

=over 4

=item 1.

C<is_inflated()> returns undef by default, so a plain value is treated as JSON text and sent as given.

=item 2.

C<inflated_is_immutable_for_cache()> returns false, so every read gets a copy from C<clone_inflated()>.

=item 3.

If C<inflate_on_each_read()> returns true, rows inflate the value again on every read instead of copying it.

=back

=head1 TYPES ON PRIMARY KEYS

This example uses the L<Extended|DBIx::QuickORM::Manual::DocSchema::Extended> documentation schema.

    package My::Type::Tag;
    use Role::Tiny::With qw/with/;
    with 'DBIx::QuickORM::Role::Type';

    sub db_type_map { return {patterns => [qr/^tag\z/]} }

    sub inflate             { my ($class, $raw,   $field, $conn) = @_; $raw }
    sub deflate             { my ($class, $value, $field, $conn) = @_; lc $value }
    sub canonical_key_value { my ($class, $value, $field, $conn) = @_; lc $value }

    sub is_inflated         { 1 }    # deflate every plain tag
    sub inflate_is_identity { 1 }    # a read returns the stored text, and inflate() is not called

    package main;

    my $tagged = DBIx::QuickORM->new(
        credentials     => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        append_autotype => ['+My::Type::Tag'],
    );

    my $tag  = $tagged->insert(post_tags => {post_id => $post_id, tag => 'Perl'});    # stored as 'perl'
    my $held = $tagged->find(post_tags => {post_id => $post_id, tag => 'PERL'});      # the cached row, with no query
    my $same = $held->row_data == $tag->row_data;                                     # true: one key

A type without C<canonical_key_value()> cannot be used on a primary key field:

    my $ok = eval {
        DBIx::QuickORM->new(
            credentials => {
                dsn  => $dsn,
                user => $user,
                pass => $pass,
            },
            types       => {post_tags => {tag => '+My::Type::Email'}},    # croaks: Email has no canonical_key_value()
        );
        1;
    };

B<NOTES:>

=over 4

=item 1.

The row cache stores each row under the string returned by C<canonical_key_value()> for the row's key (L<DBIx::QuickORM::Manual::Caching>). C<canonical_key_value()> must return the same string for every form of one key.

=item 2.

The error message suggests a fix. C<< types => {post_tags => {tag => undef}} >> leaves the field untyped, so the cache keys it by its plain value.

=item 3.

C<generate_key_value()> returns a value for a key field left out of an insert (L<DBIx::QuickORM::Manual::Keys/"GENERATED KEYS">).

=back

=head1 REGISTERING TYPES

    my $shop = DBIx::QuickORM->new(
        credentials     => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        append_autotype => ['+My::Type::Email', '+My::Type::Tag'],    # tried after UUID, JSON, DateTime, and Boolean
        types           => {users => {prefs => '+My::Type::Prefs'}},   # this field, whatever claims it
        type_options    => {'+My::Type::Email' => {format => sub { $_[0] =~ s/\s+//gr }}},    # strips spaces from every Email field
    );

    my $only = DBIx::QuickORM->new(
        credentials => {
            dsn  => $dsn,
            user => $user,
            pass => $pass,
        },
        autotype    => ['+My::Type::Prefs', 'UUID'],    # in place of the built-in list: DateTime fields are plain now
    );

B<NOTES:>

=over 4

=item 1.

For a type listed in C<autotype> or C<append_autotype>, C<db_type_map()> must return C<claims> or C<patterns>. A type used only in C<types> needs neither.

=item 2.

When several types claim a field, the first one is used.

=item 3.

C<< types => {users => {email => undef}} >> leaves a field untyped, whatever claims it.

=item 4.

C<autotype> never claims an array field (C<TEXT[]>). To set a type on an array field, name the field in C<types>.

=item 5.

To set options for one field, pass C<< types => {users => {email => {class => '+My::Type::Email', format => sub { ... }}}} >>. If you leave out C<class>, the field keeps its type.

=item 6.

The C<format> sub is called with the text returned by C<deflate()> on the type, for non-binary fields only, and must return one value. It is not called for a value sent as given.

=item 7.

A bare name (C<UUID>) is a class under C<DBIx::QuickORM::Type::>. C<+> marks a full class name. Types are loaded for you.

=item 8.

In a DSL ORM use C<type>, C<autotype>, and C<append_autotype> (L<DBIx::QuickORM::DSL>, L<DBIx::QuickORM::Manual::OrmClasses>).

=back

=head1 THE METHODS

=over 4

=item * C<inflate()>, C<deflate()> - Required.

=item * C<db_type_map()> - Returns a hashref that connects the type to column types. The default is an empty hashref.

Under C<autotype>, C<claims> lists the column types whose fields the type takes, and C<patterns> matches field names. If the type has C<db_types>, a pattern takes a field only when its column holds the same sort of data, such as text. Without C<db_types>, the name is enough.

For a column with no C<db_type>, the ORM uses C<dialects>, C<common_names>, and C<db_types> to choose the column type (L<DBIx::QuickORM::Manual::Dialects/"COLUMN TYPES">).

=item * C<is_inflated()> - Returns true if a plain value must be deflated. The default is undef, so plain values are sent as given.

=item * C<deflate_in_queries()> - Returns true if values given to C<where()> must be deflated. The default is false, so the values are sent as given. The UUID, DateTime, and Boolean types return true.

=item * C<inflated_is_immutable_for_cache()> - Returns true if a row must cache the inflated value and share it between reads. Return true only if nothing can change the value. The default is false.

=item * C<inflate_on_each_read()> - Returns true if the value must be inflated again on every read instead of being cached or copied. The JSON and Boolean types return true. The default is false.

=item * C<clone_inflated()> - Returns the copy of an inflated value used for a read. It is called when C<inflated_is_immutable_for_cache()> and C<inflate_on_each_read()> both return false. The default is a deep copy with L<Storable>.

=item * C<inflate_is_identity()> - Returns true if C<inflate()> returns the stored value unchanged, so reads skip inflating and caching. The default is false.

=item * C<canonical_key_value()> - Needed on a primary key field. It returns one string for every form of a key.

=item * C<generate_key_value()> - Optional. It returns a value for a key field left out of an insert.

=item * C<TO_JSON()> - Converts a raw value into a form suitable for JSON. The default C<TO_JSON()> on rows calls it as C<< $type->TO_JSON(\%field, $conn, $raw) >>. If a type does not override it, C<TO_JSON()> returns its last argument unchanged. To change the JSON form of a type, subclass the type and override it.

=item * C<validate_raw()> - Optional. It returns true if a value is in the field's database form. The ORM uses it to check the value returned by C<qorm_deflate()> on an object (L<DBIx::QuickORM::Manual::Values/"OBJECTS THAT DEFLATE THEMSELVES">).

=back

=cut

1;

__END__

=head1 SOURCE

The source code repository for DBIx-QuickORM can be found at
L<https://github.com/exodist/DBIx-QuickORM>.

=head1 MAINTAINERS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 AUTHORS

=over 4

=item Chad Granum E<lt>exodist7@gmail.comE<gt>

=back

=head1 COPYRIGHT

Copyright Chad Granum E<lt>exodist7@gmail.comE<gt>.

This program is free software; you can redistribute it and/or
modify it under the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut

package Test2::Harness::UI::ORM::Table::User;
use strict;
use warnings;

our $VERSION = '0.001001';

use DBIx::QuickORM::DSL qw/:table :row/;

table users => sub {
    type $_ => 'UUID' for qw/user_id/;

    schema {
        column user_id  => sub { type 'UUID'; primary_key };
        column username => sub { db_type {postgresql => 'citext', any_mysql => 'varchar(64)', sqlite => 'text'}; collate {sqlite => 'NOCASE', any => undef}; not_null; unique };
        column pw_hash  => sub { db_type 'varchar(128)' };
        column pw_salt  => sub { db_type 'varchar(64)' };
        column realname => sub { db_type {any_mysql => 'varchar(64)', any => 'text'} };
        column role     => sub { enum 'user_type'; not_null; default 'user' };

        table_options any_mysql => 'ROW_FORMAT=COMPRESSED';
    };
};

row {
    parent 'Test2::Harness::UI::ORM::Row';
};

no DBIx::QuickORM::DSL;

use Carp qw/croak/;
use Crypt::Eksblowfish::Bcrypt qw/bcrypt_hash en_base64 de_base64/;
use Test2::Util::UUID qw/gen_uuid/;

use constant COST => 8;

sub password_fields {
    my $class = shift;
    my ($pw) = @_;
    croak "password_fields() needs a password" unless defined($pw) && length($pw);

    my $salt = $class->gen_salt;
    my $hash = bcrypt_hash({key_nul => 1, cost => COST, salt => $salt}, $pw);
    return (pw_hash => en_base64($hash), pw_salt => en_base64($salt));
}

sub verify_password {
    my $self = shift;
    my ($pw) = @_;

    my ($hash, $salt) = $self->fields(qw/pw_hash pw_salt/);
    return 0 unless defined($hash) && defined($salt) && defined($pw);
    return en_base64(bcrypt_hash({key_nul => 1, cost => COST, salt => de_base64($salt)}, $pw)) eq $hash;
}

sub set_password {
    my $self = shift;
    my ($pw) = @_;
    return $self->update({$self->password_fields($pw)});
}

sub gen_salt {
    my $salt = '';
    $salt .= chr(rand() * 256) while length($salt) < 16;
    return $salt;
}

sub gen_api_key {
    my $self = shift;
    my ($name) = @_;

    croak "Must provide a key name" unless defined($name);

    return $self->orm->insert(
        api_keys => {
            user_id => $self->field('user_id'),
            value   => lc(gen_uuid()),
            status  => 'active',
            name    => $name,
        },
    );
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::ORM::Table::User - The users table.

=head1 DESCRIPTION

A person who signs in or owns runs. Its schema is part of L<Test2::Harness::UI::ORM>.

=head1 SYNOPSIS

    use Test2::Harness::UI::ORM::Table::User;

    my $user = $orm->insert(users => {
        username => 'root',
        role     => 'admin',
        Test2::Harness::UI::ORM::Table::User->password_fields('secret'),
    });

    my $ok  = $user->verify_password('secret');
    my $key = $user->gen_api_key('laptop');

=head1 ATTRIBUTES AND METHODS

=over 4

=item %fields = Test2::Harness::UI::ORM::Table::User->password_fields($password)

Returns C<pw_hash> and C<pw_salt> for the password, with a new salt, to put in
an insert or an update.

=item $salt = $class->gen_salt

Returns 16 random bytes.

=item $bool = $user->verify_password($password)

Returns true if the password is the user's. Returns false for a user with no
password.

=item $user->set_password($password)

Gives the user a new password, with a new salt.

=item $api_key = $user->gen_api_key($name)

Inserts an active API key for the user, with a new random value, and returns
its row.

=back

=head1 SOURCE

The source code repository for Test2-Harness-UI can be found at
L<https://github.com/Test-More/Test2-Harness-UI/>.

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

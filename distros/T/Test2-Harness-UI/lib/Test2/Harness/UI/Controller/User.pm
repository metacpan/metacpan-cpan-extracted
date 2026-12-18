package Test2::Harness::UI::Controller::User;
use strict;
use warnings;

our $VERSION = '0.001001';

use Text::Xslate();
use Test2::Harness::Util qw/looks_like_uuid/;
use Test2::Harness::UI::Util qw/share_dir/;
use Test2::Harness::UI::Response qw/resp error/;

use Email::Sender::Simple qw(sendmail);
use Email::Simple;
use Email::Simple::Creator;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase qw/<title/;

sub handle {
    my $self = shift;

    my $req = $self->{+REQUEST};

    my $res = resp(200);
    $res->add_css('user.css');
    $self->process_form($res) if keys %{$req->parameters};

    my $user = $req->user;

    unless ($user) {
        $res->raw_body($self->login());
        return $res;
    }

    $self->{+TITLE} = 'User Settings';

    my $tx      = Text::Xslate->new(path => [share_dir('templates')]);
    my $content = $tx->render(
        'user.tx',
        {
            base_uri => $req->base->as_string,
            user     => $user,
            keys     => $self->api_keys($user),
            emails   => $self->emails($user),
            perms    => $self->permissions($user),
        }
    );

    $res->raw_body($content);
    return $res;
}

sub api_keys {
    my $self = shift;
    my ($user) = @_;

    my $sort_val = {active => 1, disabled => 2, revoked => 3};

    my @keys = map { {api_key_id => $_->field('api_key_id'), name => $_->field('name'), value => $_->field('value'), status => $_->field('status')} } $user->follow_fk('api_keys')->all;
    return [sort { $sort_val->{$a->{status}} <=> $sort_val->{$b->{status}} } @keys];
}

sub emails {
    my $self = shift;
    my ($user) = @_;

    my $primary    = $self->orm->find(primary_email => $user->field('user_id'));
    my $primary_id = $primary ? $primary->field('email_id') : '';

    my @emails = map { {
        email_id   => $_->field('email_id'),
        local      => $_->field('local'),
        domain     => $_->field('domain'),
        verified   => $_->raw_field('verified')            ? 1 : 0,
        is_primary => $_->field('email_id') eq $primary_id ? 1 : 0,
    } } $user->follow_fk('email')->all;

    return [sort { $b->{is_primary} <=> $a->{is_primary} || $a->{domain} cmp $b->{domain} || $a->{local} cmp $b->{local} } @emails];
}

sub permissions {
    my $self = shift;
    my ($user) = @_;

    my @perms = map { {project => {name => $_->row('projects')->field('name')}, cpan_batch => $_->row('permissions')->field('cpan_batch')} } $self->orm->handle('permissions')->join('projects')->where({'permissions.user_id' => $user->field('user_id')})->all;

    return [sort { $a->{project}->{name} cmp $b->{project}->{name} } @perms];
}

my %KEY_ACTION_MAP = (enable => 'active', disable => 'disabled', revoke => 'revoked');

sub process_form {
    my $self = shift;
    my ($res) = @_;

    my $req = $self->{+REQUEST};
    my $orm = $self->orm;

    my $p = $req->parameters;

    my $action = lc($p->{action} || '');

    # This one we allow non-post, all others need post.
    if ('logout' eq $action) {
        $req->session_host->update({'user_id' => undef});
        return $res->add_msg("You have been logged out.");
    }
    elsif ($action eq 'verify') {
        my $evcode_id = $p->{verification_code}
            or return $res->add_error("Invalid verification code");

        my $code = $self->find_uuid(email_verification_codes => $evcode_id)
            or return $res->add_error("Invalid verification code");

        $orm->txn(sub {
            $orm->handle('email')->where({email_id => $code->field('email_id')})->update({verified => 1});
            $orm->handle('email_verification_codes')->where({evcode_id => $code->field('evcode_id')})->delete;
        });

        return $res->add_msg("Email address verified");
    }

    die error(405) unless $req->method eq 'POST';

    if ('login' eq $action) {
        my $username = $p->{username} or return $res->add_error("username is required");
        my $password = $p->{password} or return $res->add_error("password is required");

        my $user = $orm->handle('users')->where({username => $username})->first;

        return $res->add_error("Invalid username or password")
            unless $user && $user->verify_password($password);

        $req->session_host->update({'user_id' => $user->field('user_id')});
        return $res->add_msg("You have been logged in.");
    }

    return $self->_add_email($res) if 'add email' eq $action;

    if ('generate key' eq $action) {
        my $key_name = $p->{key_name} or return $res->add_error("a key name is required");
        my $user     = $req->user     or return $res->add_error("You must be logged in");

        my $key = $user->gen_api_key($key_name);

        return $res->add_msg("Key '$key_name' generated: " . $key->field('value'));
    }

    if ('change password' eq $action) {
        my $user           = $req->user           or return $res->add_error("You must be logged in");
        my $old_password   = $p->{old_password}   or return $res->add_error("current password is required");
        my $new_password_1 = $p->{new_password_1} or return $res->add_error("new password is required");
        my $new_password_2 = $p->{new_password_2} or return $res->add_error("new password (again) is required");

        return $res->add_error("New password fields do not match")
            unless $new_password_1 eq $new_password_2;

        return $res->add_error("Incorrect password") unless $user->verify_password($old_password);

        $user->set_password($new_password_1);

        return $res->add_msg("Password Changed.");
    }

    if ($p->{api_key_id} && $KEY_ACTION_MAP{$action}) {
        my $key_id = $p->{api_key_id};
        my $user   = $req->user or return $res->add_error("You must be logged in");

        my $key = looks_like_uuid($key_id) && $orm->handle('api_keys')->where({api_key_id => $key_id, user_id => $user->field('user_id')})->first;
        return $res->add_error("Invalid key") unless $key;

        $key->update({status => $KEY_ACTION_MAP{$action}});
        return $res->add_msg("Key status changed.");
    }

    return $self->_email_action($res, $action, $p->{email_id}) if $p->{email_id};

    return $res->add_error("Invalid form submission");
}

sub login {
    my $self = shift;

    $self->{+TITLE} = 'Login';

    my $tx = Text::Xslate->new(path => [share_dir('templates')]);
    return $tx->render(
        'login.tx',
        {
            base_uri => $self->{+REQUEST}->base->as_string,
        }
    );
}

sub send_verification_code {
    my $self = shift;
    my ($email) = @_;

    my $code = $self->orm->find_or_insert(email_verification_codes => {email_id => $email->field('email_id')}, by => ['email_id']);
    my $text = $code->field('evcode_id');

    my $config = $self->{+CONFIG};

    my $msg = Email::Simple->create(
        header => [
            To      => $email->field('local') . '@' . $email->field('domain'),
            From    => $config->email,
            Subject => "Email verification code",
        ],
        body => "Verification code: $text\n",
    );

    sendmail($msg);

    return $code;
}

sub _add_email {
    my $self = shift;
    my ($res) = @_;

    my $req = $self->{+REQUEST};
    my $orm = $self->orm;
    my $p   = $req->parameters;

    my $user = $req->user or return $res->add_error("You must be logged in");

    my $addr = $p->{new_email} // '';
    return $res->add_error("Invalid Email")
        unless $addr =~ m/^(.+)@(.+\..+)$/;

    my ($local, $domain) = ($1, $2);

    if ($orm->handle('email')->where({local => $local, domain => $domain})->first) {
        return $res->add_error("This email is already in use.");
    }

    my $email;
    my $ok = eval { $email = $orm->insert(email => {user_id => $user->field('user_id'), local => $local, domain => $domain}); 1 };
    return $res->add_error("Unable to add email: $@") unless $ok;

    $self->send_verification_code($email);

    return $res->add_msg("Email '$local\@$domain' added, please check your email for the verification code");
}

sub _email_action {
    my $self = shift;
    my ($res, $action, $email_id) = @_;

    my $req = $self->{+REQUEST};
    my $orm = $self->orm;

    looks_like_uuid($email_id) or return $res->add_error("Invalid email id");
    my $user  = $req->user or return $res->add_error("You must be logged in");
    my $email = $orm->handle('email')->where({email_id => $email_id, user_id => $user->field('user_id')})->first;
    return $res->add_error("Invalid Email") unless $email;

    if ($action eq 'make primary') {
        my $user_id = $user->field('user_id');
        my $ok      = eval {
            my $old = $orm->find(primary_email => $user_id);
            $old ? $old->update({email_id => $email_id}) : $orm->insert(primary_email => {user_id => $user_id, email_id => $email_id});
            1;
        };
        return $res->add_error("Could not make email primary: $@") unless $ok;
        return $res->add_msg("Set primary email address.");
    }
    elsif ($action eq 'delete') {
        my $primary = $orm->find(primary_email => $user->field('user_id'));
        return $res->add_error("This is your primary email address. Make another email primary first.")
            if $primary && $primary->field('email_id') eq $email->field('email_id');

        $orm->txn(sub {
            $orm->handle('email_verification_codes')->where({email_id => $email->field('email_id')})->delete;
            $orm->handle('email')->where({email_id => $email->field('email_id')})->delete;
        });
        return $res->add_msg("Email address deleted");
    }
    elsif ($action eq 'send verification code') {
        my $code = $self->send_verification_code($email);
        return $res->add_msg("Verification code sent");
    }

    return $res->add_error("Invalid form submission");
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::User - The login and user settings page.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves C</user>, which is absent in single-user
mode. It returns the login form, or the settings page of the logged-in user
for their email addresses, API keys, password, and project permissions. Its
forms post back to C</user> with an C<action>, such as C<login>, C<logout>,
C<add email>, or C<generate key>.

=head1 NOTES

=over 4

=item 1.

The primary email address cannot be deleted. Make another one primary first.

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

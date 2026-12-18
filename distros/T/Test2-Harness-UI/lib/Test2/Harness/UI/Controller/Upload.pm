package Test2::Harness::UI::Controller::Upload;
use strict;
use warnings;

our $VERSION = '0.001001';

use Text::Xslate();

use Test2::Harness::UI::UUID qw/uuid_legacy_bin/;
use Test2::Harness::Util::JSON qw/decode_json/;
use Test2::Harness::Util qw/open_file looks_like_uuid/;

use Test2::Harness::UI::Queries();

use Test2::Harness::UI::Util qw/share_dir/;
use Test2::Harness::UI::Response qw/resp error/;

use parent 'Test2::Harness::UI::Controller';
use Object::HashBase;

sub title { 'Upload A Test Log' }

sub handle {
    my $self = shift;

    my $req = $self->request;

    my $res = resp(200);

    my $run_id = $self->process_form($res) if $req->parameters->{action};

    my $tx   = Text::Xslate->new(path => [share_dir('templates')]);
    my $user = $req->user;

    if ($req->parameters->{json}) {
        $res->as_json($run_id ? (run_id => $run_id) : ());
        return $res;
    }

    $res->add_css('upload.css');

    my $content = $tx->render(
        'upload.tx',
        {
            base_uri    => $req->base->as_string,
            single_user => $self->{+CONFIG}->single_user,
            user        => $user,
            projects    => Test2::Harness::UI::Queries->new(config => $self->{+CONFIG})->projects,
        }
    );

    $res->raw_body($content);
    return $res;
}

sub process_form {
    my $self = shift;
    my ($res) = @_;

    my $req = $self->{+REQUEST};

    die error(405) unless $req->method eq 'POST';

    unless ('upload log' eq lc($req->parameters->{action})) {
        return $res->add_error('Invalid Action');
    }

    my $user = $req->user || $self->api_user($req->parameters->{api_key});

    die error(401) unless $user;

    my $file = $req->uploads->{log_file}->filename;
    my $tmp  = $req->uploads->{log_file}->tempname;

    my $project_name = $req->parameters->{project} || return $res->add_error('project is required');
    my $orm          = $self->orm;

    my $mode = $req->parameters->{mode} || 'qvfd';

    return $res->add_error("Unsupported file type, must be .jsonl.bz2, or .jsonl.gz")
        unless $file =~ m/\.jsonl\.(bz2|gz)$/i;
    my $ext = lc($1);

    my ($run_id);
    my $ok = eval {
        my $fh     = open_file($tmp, '<', ext => $ext);
        my $header = <$fh>;
        close($fh);

        $run_id = decode_json($header)->{facet_data}->{harness_run}->{run_id};
        1;
    };
    return $res->add_error("Error decoding json: $@") unless $ok;

    die error(409 => 'run already exists') if $run_id && $self->find_uuid(runs => $run_id);

    my $project = $orm->find_or_insert(projects => {name => $project_name}, by => ['name']);

    open(my $fh, '<:raw', $tmp) or die "Could not open uploaded file '$tmp': $!";

    my $run = $orm->txn(sub {
        my $log = $orm->insert(
            log_files => {
                name => $file, data => do { local $/; <$fh> }
            }
        );

        return $orm->insert(
            runs => {
                $run_id ? (run_id => $run_id) : (),
                user_id     => $user->field('user_id'),
                project_id  => $project->field('project_id'),
                mode        => $mode,
                status      => 'pending',
                log_file_id => $log->field('log_file_id'),
            },
        );
    });

    $res->add_message("Upload Success, added import to queue");
    return $run->field('run_id');
}

sub api_user {
    my $self = shift;
    my ($key_val) = @_;

    return unless $key_val;

    my $keys = $self->orm->handle('api_keys');
    my $key  = $keys->where({value => $key_val})->first;

    # Older MySQL installs stored the key's bytes reordered, in the value itself.
    $key //= $keys->where({value => uuid_legacy_bin($key_val)})->first
        if $self->{+CONFIG}->legacy_uuid_lookup && looks_like_uuid($key_val);

    return undef unless $key && $key->field('status') eq 'active';

    return $key->follow_fk('users')->only;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::Controller::Upload - The log upload page.

=head1 DESCRIPTION

Internal to Test2-Harness-UI. Serves C</upload>, which is absent in single-run
mode. It returns the upload form. A POST with C<action> set to C<upload log>
queues the C<log_file> upload, a F<.jsonl.bz2> or F<.jsonl.gz> file, for the
importer (L<Test2::Harness::UI::Importer>).

=for highlighter language=bash

    curl -F action='upload log' -F api_key=$KEY -F project=My-Dist \
         -F mode=qvfd -F json=1 -F log_file=@test.jsonl.bz2 $URL/upload

=head1 NOTES

=over 4

=item 1.

The upload requires a logged-in user, or an active API key in C<api_key>.

=item 2.

C<project> is required, and is created if it does not exist. C<mode> defaults
to C<qvfd> (L<Test2::Harness::UI::Util::ImportModes>).

=item 3.

With C<json> set it returns JSON with the C<run_id>, C<messages>, and
C<errors> in place of the page.

=item 4.

If the log names a run that already exists, the upload is refused with a 409
"run already exists" and nothing is written.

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

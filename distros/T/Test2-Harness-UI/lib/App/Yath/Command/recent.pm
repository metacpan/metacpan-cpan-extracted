package App::Yath::Command::recent;
use strict;
use warnings;

our $VERSION = '0.001001';

use POSIX qw/strftime/;
use Term::Table;
use Time::Local qw/timegm/;
use Test2::Harness::UI::Util qw/config_from_settings/;
use Test2::Harness::Util::JSON qw/decode_json/;

use parent 'App::Yath::Command';
use Test2::Harness::Util::HashBase;

use App::Yath::Options;

option_group {prefix => 'yathui', category => "List Options"} => sub {
    option max => (
        type          => 's',
        long_examples => [' 10'],
        default       => 10,
        description   => 'Max number of recent runs to show',
    );
};

sub summary { "Show a list of recent YathUI runs" }

sub group { 'log' }

sub cli_args { "" }

sub description {
    return <<"    EOT";
This command will find the last several runs from yathui or the yathui
database.

This command gets the username from the "--yathui-user USER" option (Defaults to \$ENV{USER}).
This command gets the project from the "--yathui-project PROJECT" option.
This command uses the "--max NUM" option to set how many runs to show (Defaults to 10).

    EOT
}

sub run {
    my $self = shift;

    my $args     = $self->args;
    my $settings = $self->settings;

    my $yui    = $settings->yathui;
    my $ydb    = $self->settings->prefix('yathui-db');
    my $config = config_from_settings($settings);

    my ($is_term, $use_color) = (0, 0);
    if (-t STDOUT) {
        require Term::Table::Cell;
        $is_term   = 1;
        $use_color = eval { require Term::ANSIColor; 1 };
    }

    my $project = $yui->project // die "--yathui-project is a required argument.\n";
    my $user    = $yui->user    // $ENV{USER};
    my $count   = $yui->max || 10;

    print "\nProject: $project\n   User: $user\n  Count: $count\n\n";

    my $data =
          $config->dbi_dsn
        ? $self->get_from_db($settings, $config, $project, $user, $count)
        : $self->get_from_http($settings, $yui, $project, $user, $count);

    @$data = reverse @$data;

    my $url = $yui->url;
    $url =~ s{/$}{}g if $url;

    my $header = [qw/Time Duration Status Pass Fail Retry/, "Run ID"];
    push @$header => 'Link' if $url;

    my $rows = [];
    for my $run (@$data) {
        push @$rows => [$self->_format_added($run->{added}), @{$run}{qw/duration status passed failed retried run_id/}];

        if ($url) {
            push @{$rows->[-1]} => $run->{status} ne 'broken' ? "$url/view/$run->{run_id}" : "N/A";
        }

        my $color;
        if    ($run->{status} eq 'broken')   { $color = "magenta" }
        elsif ($run->{status} eq 'pending')  { $color = "blue" }
        elsif ($run->{status} eq 'running')  { $color = "blue" }
        elsif ($run->{status} eq 'canceled') { $color = "yellow" }
        elsif ($run->{failed})               { $color = "bold red" }
        elsif ($run->{retried})              { $color = "bold cyan" }
        elsif ($run->{passed})               { $color = "bold green" }

        if ($use_color && $color) {
            $_ = Term::Table::Cell->new(value => $_, value_color => Term::ANSIColor::color($color), reset_color => Term::ANSIColor::color("reset"))
                for @{$rows->[-1]};
        }
    }

    my $table = Term::Table->new(
        header => $header,
        rows   => $rows,
    );

    print "$_\n" for $table->render;

    return 0;
}

# 'added' is UTC ISO 8601 text, shown in the local zone. An older server sent other text, which is shown as it came.
sub _format_added {
    my $self = shift;
    my ($added) = @_;

    my ($y, $mon, $d, $h, $min, $s) = ($added // '') =~ m/^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)(?:\.\d+)?Z$/ or return $added;
    my @local = localtime(timegm($s, $min, $h, $d, $mon - 1, $y));

    return strftime('%Y-%m-%d %I:%M', @local) . lc(strftime('%p', @local)) . strftime(' %Z', @local);
}

sub get_from_http {
    my $self = shift;
    my ($settings, $yui, $project, $user, $count) = @_;

    require HTTP::Tiny;
    my $ht  = HTTP::Tiny->new();
    my $url = $yui->url;
    $url =~ s{/$}{}g;
    $url .= "/recent/$project/$user/$count";
    my $res = $ht->get($url);

    die "Could not get recent runs from '$url'\n$res->{status}: $res->{reason}\n$res->{content}\n"
        unless $res->{success};

    return decode_json($res->{content});
}

sub get_from_db {
    my $self = shift;
    my ($settings, $config, $project, $user, $count) = @_;

    my $runs = $config->orm->vague_run_search(
        username     => $user,
        project_name => $project,
        query        => {},
        limit        => $count,
        list         => 1,
    );

    return Test2::Harness::UI::ORM::Table::Run->batch_json([$runs->all]);
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::Yath::Command::recent - List a user's recent runs of a project.

=head1 DESCRIPTION

Prints a table of the latest runs with their times, durations, statuses,
counts, and run ids. Times are shown in the local zone, with its name, such as
C<2026-12-03 07:19am PST>. It reads them from the database given by the
C<--yathui-db-*> options (L<App::Yath::Plugin::YathUIDB>), or from the UI at
C<--yathui-url> otherwise. With C<--yathui-url> each row also links to the
run.

=head1 SYNOPSIS

=for highlighter language=bash

    yath recent --yathui-project My-Dist
    yath recent --yathui-project My-Dist --yathui-user alice --max 20 --yathui-url https://yathui.example.com

=head1 OPTIONS

=over 4

=item --yathui-project NAME

Required: The project.

=item --yathui-user NAME

The user. The default is C<$ENV{USER}>.

=item --max NUM

How many runs to show. The default is 10.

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

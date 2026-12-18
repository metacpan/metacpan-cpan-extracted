package App::Yath::Command::upload;
use strict;
use warnings;

our $VERSION = '0.001001';

use IO::Uncompress::Bunzip2 qw($Bunzip2Error);
use IO::Uncompress::Gunzip qw($GunzipError);

use Test2::Harness::UI::Util qw/ config_from_settings /;
use Test2::Harness::Util::JSON qw/decode_json/;

use Test2::Harness::Renderer::UIDB;

use parent 'App::Yath::Command';
use Test2::Harness::Util::HashBase;

use App::Yath::Options;

include_options(
    'App::Yath::Options::PreCommand',
);

sub summary { "Use the YathUIDB plugin to upload a log file" }

sub group { 'log' }

sub cli_args { "[--] event_log.jsonl[.gz|.bz2]" }

sub description {
    return <<"    EOT";
    EOT
}

sub run {
    my $self = shift;

    my $args     = $self->args;
    my $settings = $self->settings;

    shift @$args if @$args && $args->[0] eq '--';

    my $file = shift @$args or die "You must specify a log file";
    die "'$file' is not a valid log file"       unless -f $file;
    die "'$file' does not look like a log file" unless $file =~ m/\.jsonl(\.(gz|bz2))?$/;

    die "The YathUIDB plugin is required" unless $settings->check_prefix('yathui-db');

    my $fh;
    if ($file =~ m/\.bz2$/) {
        $fh = IO::Uncompress::Bunzip2->new($file) or die "Could not open bz2 file: $Bunzip2Error";
    }
    elsif ($file =~ m/\.gz$/) {
        $fh = IO::Uncompress::Gunzip->new($file) or die "Could not open gz file: $GunzipError";
    }
    else {
        open($fh, '<', $file) or die "Could not open log file: $!";
    }

    my $config = config_from_settings($settings);

    my $ydb  = $self->settings->prefix('yathui-db');
    my $yath = $settings->yathui;
    my $user = $yath->user || $ENV{USER};

    my $renderer = Test2::Harness::Renderer::UIDB->new(
        config   => $config,
        settings => $settings,
        user     => $user,
    );

    my $is_term = -t STDOUT ? 1 : 0;

    print "\n" if $is_term;

    local $| = 1;
    while (my $line = <$fh>) {
        my $ln = $.;

        print "\033[Fprocessing log line: $ln\n"
            if $is_term;

        next if $line =~ m/^null$/ims;

        my $ok = eval {
            my $event = decode_json($line);
            $renderer->_render_event($event);
            1;
        };
        my $err = $@;
        next if $ok;

        die "Error processing log on line $ln: $err";
    }

    print "Upload Complete\n";

    $renderer->finish();

    return 0;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

App::Yath::Command::upload - Write a yath log file into the UI database.

=head1 DESCRIPTION

Reads a log file and writes its run into the database given by the
C<--yathui-db-*> options (L<App::Yath::Plugin::YathUIDB>), as
L<Test2::Harness::Renderer::UIDB> does during a live run. Unlike the upload
page, it needs no importer.

=head1 SYNOPSIS

=for highlighter language=bash

    yath upload --yathui-db-dsn 'dbi:Pg:dbname=yathui' --yathui-project My-Dist test.jsonl.bz2

=head1 OPTIONS

Takes the C<--yathui-db-*> options, C<--yathui-project>, C<--yathui-user>
(default C<$ENV{USER}>), and C<--yathui-mode>
(L<Test2::Harness::UI::Util::ImportModes>).

=head1 NOTES

=over 4

=item 1.

The log may be F<.jsonl>, F<.jsonl.gz>, or F<.jsonl.bz2>.

=item 2.

Dies at the first line it cannot store, with the line number.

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

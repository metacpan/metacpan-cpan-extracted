package Test2::Harness::UI::CPANImporter;
use strict;
use warnings;

our $VERSION = '0.001000';

use Carp qw/croak/;

use HTTP::Tiny;
use File::Temp qw/tempdir/;
use IO::Uncompress::Gunzip qw/gunzip/;

use Object::HashBase qw/<config <dir/;
use DBIx::QuickORM::Value qw/sql/;

sub init {
    my $self = shift;

    croak "'config' is a required attribute"
        unless $self->{+CONFIG};

    my $dir = tempdir();
    $self->{+DIR} = $dir;
}

sub run {
    my $self = shift;

    my $batch = int(time);

    my $orm     = $self->{+CONFIG}->orm;
    my $details = $self->download('02packages.details.txt');
    my $perms   = $self->download('06perms.txt');

    my $mod_pkg_map = {};
    open(my $dfh, '<', $details) or die "Could not open $details for reading: $!";
    my $header = 1;
    while (my $line = <$dfh>) {
        chomp($line);
        next if $header && $line;
        $header = 0;
        next unless $line;

        my ($mod, $ver, $pkg) = split /\s+/, $line;
        $pkg =~ s{^.*/}{}g;
        $pkg =~ s{-[^A-Za-z_].*$}{}g;

        $mod_pkg_map->{$mod} = $pkg;
    }
    close($dfh);

    # The email columns compare without case, so PAUSE ids are matched in lower case.
    my %user_ids = map { (lc($_->field('local')) => $_->field('user_id')) } $orm->handle('email')->where({domain => 'cpan.org', verified => 1})->fields([qw/local user_id/])->all;
    my %project_ids;

    open(my $pfh, '<', $perms) or die "Could not open $perms for reading: $!";
    $header = 1;
    while (my $line = <$pfh>) {
        chomp($line);
        next if $header && $line;
        $header = 0;

        my ($mod, $id) = split /,/, $line;

        my $user_id      = $user_ids{lc($id // '')} or next;
        my $project_name = $mod_pkg_map->{$mod}     or next;
        my $project_id   = $project_ids{$project_name} //= $orm->find_or_insert(projects => {name => $project_name}, by => ['name'])->field('project_id');

        my %key = (project_id => $project_id, user_id => $user_id);
        if (my $perm = $orm->handle('permissions')->where(\%key)->first) {
            $perm->update({updated => sql('CURRENT_TIMESTAMP'), cpan_batch => $batch});
        }
        else {
            $orm->insert(permissions => {%key, cpan_batch => $batch});
        }
    }
    close($pfh);

    $orm->handle('permissions')->where({cpan_batch => {'!=' => $batch}})->delete;
}

sub download {
    my $self = shift;
    my ($file) = @_;

    my $path = $self->{+DIR} . '/' . $file;

    my $resp = HTTP::Tiny->new->get("http://www.cpan.org/modules/${file}.gz");
    die "Could not download ${file}.gz" unless $resp->{success};
    open(my $fh, '>', $path) or die "Could not open $path for writing: $!";
    gunzip(\($resp->{content}) => $fh);
    close($fh);

    return $path;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Test2::Harness::UI::CPANImporter - Grants project permissions from CPAN's PAUSE data.

=head1 DESCRIPTION

Downloads the PAUSE package and permission lists from L<http://www.cpan.org>.
Every user with a verified C<cpan.org> email address gets permission on each
project named after a distribution that user's PAUSE id has permissions on.

=head1 SYNOPSIS

    use Test2::Harness::UI::CPANImporter;

    Test2::Harness::UI::CPANImporter->new(config => $config)->run;

=head1 ATTRIBUTES AND METHODS

=over 4

=item $config = $importer->config

Returns the L<Test2::Harness::UI::Config>.

=item $path = $importer->dir

Returns the temporary directory the lists are downloaded to.

=item $importer->run

Downloads both lists and updates the permissions table.

=item $path = $importer->download($file)

Downloads C<$file.gz> from L<http://www.cpan.org/modules/>, unpacks it into
C<dir()>, and returns its path. Dies if the download fails.

=back

=head1 NOTES

=over 4

=item 1.

C<run()> removes permissions that an earlier call granted and that PAUSE no
longer lists. Permissions added another way are kept.

=item 2.

Projects that do not exist yet are created.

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

package Blog::Release::CLI::Role::Base;
our $VERSION = '0.001';
# ABSTRACT: Shared options and helpers for CLI actions

use Moo::Role;
use feature qw(say);
use Blog::Release::Config;
use Blog::Release::Database;
use Blog::Release::Scheduler;

has 'config' => (
  is => 'lazy',
);

has 'db' => (
  is => 'lazy',
);

has scheduler => (
  is => 'lazy',
);

has dry => (
  is => 'lazy',
);

has verbose => (
  is => 'lazy',
);

sub _build_dry {
  my $self = shift;
  return $self->_cli_args->{dry_run} // 0;
}

sub _build_verbose {
  my $self = shift;
  return $self->_cli_args->{verbose} // 0;
}


sub _build_config {
  my $self = shift;
  my $config_file = $self->_cli_args->{config} // 'release.yml';
  $self->_croak("Config file $config_file not found") unless -f $config_file;
  return Blog::Release::Config->new(config_file => $config_file);
}

sub _build_db {
  my $self = shift;
  return Blog::Release::Database->new(config => $self->config);
}

sub _build_scheduler {
  my $self = shift;
  return Blog::Release::Scheduler->new(
    config   => $self->config,
    dry_run  => $self->dry,
    future   => $self->_cli_args->{future} // 0,
    reschedule_only => $self->_cli_args->{republish} // 0,
  );
}

sub dry_run_say {
  my $self = shift;
  return unless $self->dry;
  say "[DRY RUN] " . shift;
}

sub say_verbose {
  my $self = shift;
  return unless $self->verbose;
  say shift;
}

sub _croak {
  my $self = shift;
  my $msg  = shift;
  return $self->as_help(1, $msg)->run;
}



1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Blog::Release::CLI::Role::Base - Shared options and helpers for CLI actions

=head1 VERSION

version 0.001

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026 by Wesley Schwengle.

This is free software, licensed under:

  The GNU Affero General Public License, Version 3, November 2007

=cut

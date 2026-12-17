package Google::RestApi::DriveApi3::Revision;

our $VERSION = '2.2.9';

use Google::RestApi::Setup;

use parent 'Google::RestApi::SubResource';

sub new {
  my $class = shift;
  state $check = signature(
    bless => !!0,
    named => [
      file => HasApi,
      id   => Str, { optional => 1 },
    ],
  );
  return bless $check->(@_), $class;
}

sub _uri_base { 'revisions' }
sub _parent_accessor { 'file' }

sub get {
  my $self = shift;
  state $check = signature(
    bless => !!0,
    named => [
      fields            => Str, { optional => 1 },
      acknowledge_abuse => Bool, { default => 0 },
    ],
  );
  my $p = $check->(@_);

  $self->require_id('get');

  my %params;
  $params{fields} = $p->{fields} if defined $p->{fields};
  $params{acknowledgeAbuse} = 'true' if $p->{acknowledge_abuse};

  return $self->api(params => \%params);
}

sub update {
  my $self = shift;
  state $check = signature(
    bless => !!0,
    named => [
      keep_forever              => Bool, { optional => 1 },
      publish_auto              => Bool, { optional => 1 },
      published                 => Bool, { optional => 1 },
      published_outside_domain  => Bool, { optional => 1 },
      _extra_                   => slurpy HashRef,
    ],
  );
  my $p = named_extra($check->(@_));

  $self->require_id('update');

  my %content;
  $content{keepForever} = $p->{keep_forever} ? \1 : \0 if defined $p->{keep_forever};
  $content{publishAuto} = $p->{publish_auto} ? \1 : \0 if defined $p->{publish_auto};
  $content{published} = $p->{published} ? \1 : \0 if defined $p->{published};
  $content{publishedOutsideDomain} = $p->{published_outside_domain} ? \1 : \0
    if defined $p->{published_outside_domain};

  DEBUG(sprintf("Updating revision '%s' on file '%s'", $self->{id}, $self->file()->file_id()));
  return $self->api(
    method  => 'patch',
    content => \%content,
  );
}

sub delete {
  my $self = shift;

  $self->require_id('delete');

  DEBUG(sprintf("Deleting revision '%s' from file '%s'", $self->{id}, $self->file()->file_id()));
  return $self->api(method => 'delete');
}

sub revision_id { shift->{id}; }
sub file { shift->{file}; }

1;

__END__

=head1 NAME

Google::RestApi::DriveApi3::Revision - Revision object for Google Drive files.

=head1 SYNOPSIS

 # List all revisions
 my @revisions = $file->revisions();

 # Get a specific revision
 my $rev = $file->revision(id => 'revision_id');
 my $details = $rev->get();

 # Update revision settings
 $rev->update(keep_forever => 1);

 # Delete a revision
 $rev->delete();

=head1 DESCRIPTION

Represents a revision of a Google Drive file. Supports reading, updating,
and deleting revisions.

=head1 METHODS

=head2 get(fields => $fields, acknowledge_abuse => $bool)

Gets revision details. Requires revision ID.

=head2 update(keep_forever => $bool, ...)

Updates revision settings. Requires revision ID.

Options:
- keep_forever: Whether to keep this revision forever
- publish_auto: Whether future revisions auto-publish
- published: Whether this revision is published
- published_outside_domain: Whether published outside domain

=head2 delete()

Deletes the revision. Requires revision ID.

=head2 revision_id()

Returns the revision ID.

=head2 file()

Returns the parent File object.

=head1 AUTHORS

=over

=item

Robin Murray nibor.yarrum+cpan@gmail.com

=back

=head1 COPYRIGHT

Copyright (c) 2019-2026 Robin Murray. All rights reserved.

This program is free software; you may redistribute it and/or modify it under the same terms as Perl itself.

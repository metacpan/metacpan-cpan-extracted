# Copyright (c) 2025-2026 Philipp Schafft

# licensed under Artistic License 2.0 (see LICENSE file)

# ABSTRACT: Module for interacting with file stores


package File::FStore::Adder;

use v5.10;
use strict;
use warnings;

use Carp;
use File::Spec;
use Data::Identifier;

use File::FStore::File;

use parent 'File::FStore::Base';

our $VERSION = v0.09;


sub link_in {
    my ($self, $if) = @_;
    my $tmpname = $self->_temp_filename;

    link($if, $tmpname) or croak $!;
}


sub move_in {
    my ($self, $if) = @_;
    my $tmpname = $self->_temp_filename;

    rename($if, $tmpname) or croak $!;
}


sub write_in {
    my ($self, $type, $cb, @opts) = @_;
    my $tmpname = $self->_temp_filename;

    croak 'Stray options passed' if scalar @opts;
    croak 'Invalid type' unless defined $type;

    if ($type eq 'handle') {
        open(my $handle, '>', $tmpname) or croak $!;
        $handle->binmode;
        $self->$cb($handle);
    } elsif ($type eq 'filename') {
        $self->$cb($tmpname);
    } elsif ($type eq 'data') {
        open(my $handle, '>', $tmpname) or croak $!;
        $handle->binmode;
        $handle->print($cb) or die $!;
    } else {
        ...
    }
}


sub set {
    my ($self, $domain, $key, $value) = @_;
    my $data;

    # get things in standard format:
    if (defined($key)) {
        if (defined($value)) {
            $data = {$domain => {$key => $value}};
        } else {
            $data = {$domain => $key};
        }
    } else {
        $data = $domain;
    }

    # now try to merge:
    foreach my $cdomain (keys %{$data}) {
        my $ddata = $data->{$cdomain};
        my $dd = $self->{data}{$cdomain} // croak 'Invalid domain: '.$cdomain;

        foreach my $key (keys %{$ddata}) {
            my $v = $ddata->{$key} // next;
            $dd->{$key} //= $v;
            croak 'Data mismatch domain '.$cdomain.' key '.$key if $dd->{$key} ne $v;
        }
    }
}


sub done {
    my ($self) = @_;
    my $link = $self->fii->for_link($self->_temp_filename);
    my $inode = $link->inode;
    my %data = (
        properties => {%{$self->{data}{properties}}},
        digests    => {%{$self->{data}{digests}}},
    );

    return if defined $self->{done};
    $self->{done} = 1;

    foreach my $lifecycle (qw(final current)) {
        if (defined(my $v = $link->get('size', default => undef))) {
            $data{properties}{size} //= $v;
            croak 'Invalid size' if $data{properties}{size} != $v;
        }

        if (defined(my $v = $link->get('mediatype', default => undef))) {
            $data{properties}{mediasubtype} //= $v;
            croak 'Invalid mediasubtype' if $data{properties}{mediasubtype} ne $v;
        }

        if (defined(my $v = $link->get('contentise', default => undef))) {
            $data{properties}{contentise} //= $v;
            croak 'Invalid contentise' if $data{properties}{contentise} ne $v;
        }

        foreach my $digest (@{$self->_used_digests}, @{$self->_used_digests_ni}, @{$self->_extra_digests}) {
            if (defined(my $v = $inode->digest($digest, lifecycle => $lifecycle, default => undef))) {
                $data{digests}{$digest} //= $v;
                croak 'Digest mismatch for '.$digest if $data{digests}{$digest} ne $v;
            }
        }
    }

    $self->set(\%data);

    if (defined $data{properties}{contentise}) {
        my $contentise = $self->{contentise} = Data::Identifier->new(ise => $data{properties}{contentise});
        my @res = $self->store->query(properties => contentise => $contentise->uuid);
        if (scalar @res) {
            croak 'File already in store';
        }
    }
}


sub reset {
    my ($self) = @_;

    if (defined(my $fn = delete($self->{temp_filename}))) {
        unlink($fn);
    };

    %{$self} = (
        store => $self->store,
        data => {
            properties  => {},
            digests     => {},
        },
    );
}


#@returns File::FStore::File
sub insert {
    my ($self) = @_;
    my $tmpname = $self->_temp_filename;
    my $store = $self->store;
    my $dbname;
    my $fullname;
    my File::FStore::File $file;

    $self->done;
    $dbname = $self->_target_filename;

    {
        my @res = (
            $store->query(properties => contentise => $self->contentise),
            $store->query(dbname => $dbname),
        );
        if (scalar @res) {
            croak 'File already in store';
        }
    }

    $fullname = $store->_file(v2 => store => $dbname);
    if (-e $fullname) {
        croak 'File with duplicates dbname already in store';
    }

    mkdir($store->_directory(v2 => store => $self->_target_dirname)); # ignore errors.
    rename($tmpname => $fullname) or croak $!;

    $store->scan(update => 'none', no_digests => 1);
    $file = $store->query(dbname => $dbname);

    $file->set($self->{data});
    $file->update(no_digests => 1);

    $self->reset;
    
    return $file;
}

# ---- Private helpers ----
sub DESTROY {
    my ($self) = @_;
    $self->reset;
}

sub _new {
    my ($pkg, %opts) = @_;
    my $self = $pkg->SUPER::_new(%opts);

    $self->store->_init_store_style;
    $self->reset;

    return $self;
}

sub _temp_filename {
    my ($self) = @_;
    return $self->{temp_filename} //= do {
        state $c = int(rand 65535);
        my $base = sprintf('tmp.%u.%u.%u.%u.%u.%u.%u',
            $$, $^T, time,
            int(rand 65535), int($self->store), int($self),
            $c++,
        );
        my $filename = $self->store->_file(v2 => store => $base);

        croak 'Tempfile already exists: '.$filename if -e $filename;

        $filename;
    };
}

sub _target_dirname {
    my ($self) = @_;
    my $store_style = $self->store->setting('store_style') // File::FStore->DEFAULT_STORE_STYLE;

    if ($store_style eq '1-level-contentise') {
        return 'by-contentise';
    } elsif ($store_style eq '2-level-contentise') {
        my $contentise = $self->contentise;
        return File::Spec->catdir('by-contentise', substr($contentise, 0, 2));
    }

    croak 'BUG: Invalid store style';
}

sub _target_filename {
    my ($self) = @_;
    my $store_style = $self->store->setting('store_style') // File::FStore->DEFAULT_STORE_STYLE;

    if ($store_style eq '1-level-contentise' || $store_style eq '2-level-contentise') {
        my $contentise = $self->contentise;
        return $self->{target_filename} //= File::Spec->catfile($self->_target_dirname, $contentise);
    }

    croak 'BUG: Invalid store style';
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

File::FStore::Adder - Module for interacting with file stores

=head1 VERSION

version v0.09

=head1 SYNOPSIS

    use File::FStore;

    my File::FStore $store = File::FStore->new(path => '...');

    my File::FStore::Adder $adder = $store->new_adder;

    $adder->move_in($filename);
    $adder->set(...);

    my File::FStore::File $file = $adder->insert;

This package implements an Adder, a helper object that can be used to add files to the store.

This package inherits from L<File::FStore::Base>.

=head1 METHODS

=head2 link_in

    $adder->link_in($filename);

Moves the given file in by means of adding a new hardlink.
This will not destroy the original hardlink.

This however requires filesystem support for multiple hardlinks,
as well as the source file being on the same filesystem as the store.

Also after L</insert> has been called no changes to the file (using any of it's names)
are allowed anymore.

This method C<die>s if there is any problem.

See also:
L</move_in>.

=head2 move_in

    $adder->move_in($filename);

Moves the given file in by means of renaming the file.
This will destroy the original hardlink.

This will require the source file being on the same filesystem as the store.

Once this call was successful the file is no longer available under the old name.

If the file is not added to the store the file is unlinked.

This method C<die>s if there is any problem.

See also:
L</link_in>.

=head2 write_in

    $adder->write_in($type => $arg);

(experimental since v0.09)

Transfers data into a temporary file for adding.
The meaning of C<$arg> depends on C<$type>.

For those where the types where C<$arg> is a callback this method will die if the callback dies.

Multiple calls to this method will overwrite each other with only the last one being kept for the </insert>.

The following types are supported:

=over

=item C<handle>

C<$arg> is a callback (subref) that gets a filehandle that is open (in binmode) for writing as first argument.
The callback should write the content in question to the handle.

The handle is no longer valid after the callback returned.

=item C<filename>

C<$arg> is a filename that can be opened for writing.
This should only be used in cases where the C<handle> type cannot be used.

The filename is no longer valid after the callback returned.

=item C<data>

C<$arg> is a raw byte string (not a Perl Unicode string) that is considered the content of the file.

This should only be used with small data as the content is requires the content in memory.

=back

=head2 set

    $file->set($domain => $key => $value);
    # or:
    $file->set($domain => {$key => $value});
    # or:
    $file->set({$domain => {$key => $value}});

This sets a value on the file to be added alike L<File::FStore::File/set>.
This method works the same way as said method including safety checks.

=head2 done

    $adder->done;

Marks the adder as done with all changes, but not yet inserted.
This method C<die>s on error or on state mismatch.

B<Note:>
You normally don't need to call this method manually.

B<Note:>
All calls to L</set> must be done before calling this method.
Also all changes to the file must be done before.
After calling this method the file is considered read-only.

B<Note:>
Calling this early can cause errors to be hidden or placed out of context.

=head2 reset

    $adder->reset;

Resets the adder. Any data that has already been set is removed.
Any temporary files are removed.
Files moved in with L</move_in> are unlinked.

=head2 insert

    my File::FStore::File $file = $adder->insert;

Performs the actual insert of the file into the store.

This method C<die>s on error or returns the L<File::FStore::File> object of
the freshly inserted file.

B<Note:>
This adder is in undefined state after this call.
The only save method to call after this is L</reset>.

=head1 AUTHOR

Philipp Schafft <lion@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2025-2026 by Philipp Schafft <lion@cpan.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut

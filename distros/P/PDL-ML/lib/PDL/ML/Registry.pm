package PDL::ML::Registry;

use 5.016;
use strict;
use warnings;
use Carp qw(croak);
use Digest::SHA ();
use Fcntl qw(:DEFAULT :flock);
use File::Copy qw(move);
use File::Path qw(make_path);
use File::Spec ();
use File::Temp ();
use JSON::PP ();

our $VERSION = '0.008';

my $VALID_ID_RE = qr/\A[A-Za-z0-9._-]+\z/;

sub CLONE_SKIP { 1 }

sub _validate_id {
    my ($val, $label) = @_;
    croak "$label is required" unless defined $val && length $val;
    croak "Invalid $label '$val'"
        if $val eq '.' || $val eq '..' || $val !~ $VALID_ID_RE;
    return $val;
}

sub new {
    my ($class, %opts) = @_;
    my $root = $opts{root};
    croak 'root directory is required' unless defined $root && length $root;
    make_path($root) unless -d $root;

    return bless {
        root      => $root,
        json_path => File::Spec->catfile($root, 'registry.json'),
        lock_path => File::Spec->catfile($root, 'registry.lock'),
    }, $class;
}

sub _with_lock {
    my ($self, $mode, $code) = @_;
    make_path($self->{root}) unless -d $self->{root};
    sysopen(my $lfh, $self->{lock_path}, O_RDWR | O_CREAT, 0600)
        or croak "Cannot open lockfile '$self->{lock_path}': $!";
    flock($lfh, $mode)
        or do {
            close $lfh;
            croak "Cannot lock '$self->{lock_path}': $!";
        };
    my @res;
    my $wantarray = wantarray;
    my $ok = eval {
        if ($wantarray) {
            @res = $code->();
        }
        elsif (defined $wantarray) {
            $res[0] = $code->();
        }
        else {
            $code->();
        }
        1;
    };
    my $err = $@;
    flock($lfh, LOCK_UN);
    close $lfh;
    die $err unless $ok;
    return $wantarray ? @res : $res[0];
}

sub _read_state {
    my ($self) = @_;
    my $path = $self->{json_path};
    return { models => {} } unless -e $path;
    croak "Registry file '$path' is empty" if -z $path;

    open my $fh, '<:raw', $path
        or croak "Cannot read '$path': $!";
    local $/;
    my $raw = <$fh>;
    close $fh;

    my $data = eval { JSON::PP::decode_json($raw) };
    croak "Corrupt registry JSON in '$path': $@" unless defined $data && ref($data) eq 'HASH';
    $data->{models} //= {};
    return $data;
}

sub _write_state {
    my ($self, $state) = @_;
    my $json = JSON::PP->new->utf8->canonical->pretty->encode($state);
    my $tmp = File::Temp->new(
        DIR      => $self->{root},
        TEMPLATE => '.registry.XXXXXX',
        UNLINK   => 0,
    );
    my $tmp_name = $tmp->filename;
    binmode $tmp, ':raw';
    my $ok = eval {
        print {$tmp} $json or die "Write failed: $!";
        $tmp->flush;
        close $tmp or die "Close failed: $!";
        move($tmp_name, $self->{json_path})
            or die "Move '$tmp_name' to '$self->{json_path}' failed: $!";
        1;
    };
    if (!$ok) {
        my $err = $@;
        unlink $tmp_name if -e $tmp_name;
        croak "Failed to persist registry: $err";
    }
    return 1;
}

sub register {
    my ($self, $model, $version, %opts) = @_;
    _validate_id($model, 'model name');
    _validate_id($version, 'version');

    my $artifact = $opts{artifact};
    croak 'artifact path is required' unless defined $artifact && length $artifact;
    croak "artifact '$artifact' must be a readable regular file"
        unless -f $artifact && -r $artifact;

    my $meta = exists $opts{metadata} ? $opts{metadata} : {};
    croak 'metadata must be a hashref' unless ref($meta) eq 'HASH';

    my $sha = Digest::SHA->new(256)->addfile($artifact)->hexdigest;

    return $self->_with_lock(LOCK_EX, sub {
        my $state = $self->_read_state;
        my $m = ($state->{models}{$model} ||= {
            versions      => {},
            aliases       => {},
            alias_history => {},
        });
        if (exists $m->{versions}{$version}) {
            croak "Version '$version' already registered for model '$model'";
        }
        my $rec = {
            model         => $model,
            version       => $version,
            artifact      => $artifact,
            sha256        => $sha,
            metadata      => $meta,
            registered_at => time,
        };
        $m->{versions}{$version} = $rec;
        $self->_write_state($state);
        return $rec;
    });
}

sub list_models {
    my ($self) = @_;
    return $self->_with_lock(LOCK_SH, sub {
        my $state = $self->_read_state;
        return sort keys %{ $state->{models} };
    });
}

sub get_version {
    my ($self, $model, $version) = @_;
    _validate_id($model, 'model name');
    _validate_id($version, 'version');

    return $self->_with_lock(LOCK_SH, sub {
        my $state = $self->_read_state;
        my $m = $state->{models}{$model} or return undef;
        return $m->{versions}{$version};
    });
}

sub set_alias {
    my ($self, $model, $alias, $version) = @_;
    _validate_id($model, 'model name');
    _validate_id($alias, 'alias');
    _validate_id($version, 'version');

    return $self->_with_lock(LOCK_EX, sub {
        my $state = $self->_read_state;
        my $m = $state->{models}{$model}
            or croak "Unknown model '$model'";
        my $rec = $m->{versions}{$version}
            or croak "Unknown version '$version' for model '$model'";

        my $curr = $m->{aliases}{$alias};
        if (defined $curr && $curr eq $version) {
            return $rec;
        }
        if (defined $curr) {
            push @{ $m->{alias_history}{$alias} ||= [] }, $curr;
        }
        $m->{aliases}{$alias} = $version;
        $self->_write_state($state);
        return $rec;
    });
}

sub promote {
    my ($self, $model, $version) = @_;
    return $self->set_alias($model, 'production', $version);
}

sub resolve {
    my ($self, $model, $alias) = @_;
    $alias = 'production' unless defined $alias;
    _validate_id($model, 'model name');
    _validate_id($alias, 'alias');

    return $self->_with_lock(LOCK_SH, sub {
        my $state = $self->_read_state;
        my $m = $state->{models}{$model} or return undef;
        my $ver = $m->{aliases}{$alias};
        return undef unless defined $ver;
        return $m->{versions}{$ver};
    });
}

sub rollback {
    my ($self, $model, $alias) = @_;
    $alias = 'production' unless defined $alias;
    _validate_id($model, 'model name');
    _validate_id($alias, 'alias');

    return $self->_with_lock(LOCK_EX, sub {
        my $state = $self->_read_state;
        my $m = $state->{models}{$model}
            or croak "Unknown model '$model'";
        my $hist = $m->{alias_history}{$alias};
        croak "No prior target to rollback for alias '$alias' on model '$model'"
            unless ref($hist) eq 'ARRAY' && @{$hist};

        my $prev = pop @{$hist};
        $m->{aliases}{$alias} = $prev;
        $self->_write_state($state);
        return $m->{versions}{$prev};
    });
}

1;
__END__

=head1 NAME

PDL::ML::Registry - File-backed JSON model registry with aliases and rollback

=head1 SYNOPSIS

    use PDL::ML::Registry;

    my $reg = PDL::ML::Registry->new(root => '/path/to/registry');
    $reg->register('fraud', 'v1', artifact => 'fraud_v1.onnx');
    $reg->promote('fraud', 'v1');
    my $rec = $reg->resolve('fraud', 'production');

=head1 DESCRIPTION

C<PDL::ML::Registry> provides a lightweight, file-backed JSON model registry
with advisory C<flock> locking, Windows-safe atomic replacement, SHA-256
artifact hashing, immutable versions, named aliases, and LIFO alias rollback.

=head1 METHODS

=head2 new

=for ref

Create a registry handle rooted at a local directory.

=for usage

    my $reg = PDL::ML::Registry->new(root => $dir);

Creates C<$dir> if it does not already exist.

=head2 register

=for ref

Register an immutable model version with a SHA-256 artifact digest.

=for usage

    my $rec = $reg->register($model, $version,
        artifact => $path, metadata => \%meta);

Validates identifiers, verifies that C<$path> is a readable regular file,
computes its SHA-256 digest, and croaks if C<($model, $version)> already exists.

=head2 list_models

=for ref

Return the sorted list of registered model names.

=for usage

    my @models = $reg->list_models;

=head2 get_version

=for ref

Fetch the metadata record for a specific model version.

=for usage

    my $rec = $reg->get_version($model, $version);

Returns C<undef> if the model or version is not registered.

=head2 set_alias

=for ref

Point an alias at a registered model version, recording prior targets.

=for usage

    my $rec = $reg->set_alias($model, $alias, $version);

Setting an alias to its current version is an idempotent no-op.

=head2 promote

=for ref

Promote a model version to the C<production> alias.

=for usage

    my $rec = $reg->promote($model, $version);

Shorthand for C<< $reg->set_alias($model, 'production', $version) >>.

=head2 resolve

=for ref

Resolve an alias (defaulting to C<production>) to its version record.

=for usage

    my $rec = $reg->resolve($model);
    my $rec = $reg->resolve($model, 'staging');

Returns C<undef> if the model or alias does not exist.

=head2 rollback

=for ref

Roll back an alias (defaulting to C<production>) to its previous version.

=for usage

    my $rec = $reg->rollback($model);
    my $rec = $reg->rollback($model, 'staging');

Pops the previous distinct target from the alias history stack and croaks if no
prior target exists.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut

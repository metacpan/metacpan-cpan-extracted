package PETSGI::App::Files;

use strict;
use warnings;

use Cwd qw(abs_path);
use Dispatch::Fu qw(dispatch on);
use File::Spec;
use Fcntl qw(:flock);
use POSIX qw(strftime);
use PETSGI::Directory::Entry;
use PETSGI::Response;
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;

    my $root = abs_path($args{root} || '.');
    die "root is not a directory\n" unless defined $root && -d $root;

    my $profile = lc($args{profile} || 'all');
    my $include_dirs = exists $args{include_dirs}
        ? ($args{include_dirs} ? 1 : 0)
        : ($profile eq 'petdisk-max' ? 0 : 1);

    my %self = (
        root            => $root,
        profile         => $profile,
        include_dirs    => $include_dirs,
        read_only       => $args{read_only} ? 1 : 0,
        case_insensitive => exists $args{case_insensitive}
            ? ($args{case_insensitive} ? 1 : 0)
            : 1,
        filter          => $args{filter},
        title           => $args{title} || 'PETSGI FILES',
    );

    return baptise \%self, $class, qw(
        root profile include_dirs read_only case_insensitive filter title
    );
}

sub call {
    my ($self, $request) = @_;

    return dispatch {
        my $req = shift;
        return $req->operation;
    } $request,
      on DIRECTORY          => sub { return $self->_directory(shift) },
      on STAT               => sub { return $self->_stat(shift) },
      on READ               => sub { return $self->_read(shift) },
      on RESOLVE            => sub { return $self->_resolve(shift) },
      on CREATE             => sub { return $self->_write(shift) },
      on APPEND             => sub { return $self->_write(shift) },
      on UPDATE             => sub { return $self->_write(shift) },
      on BAD_REQUEST        => sub { return PETSGI::Response->error(400) },
      on METHOD_NOT_ALLOWED => sub { return PETSGI::Response->error(405) };
}

sub handle {
    my ($self, @args) = @_;
    return $self->call(@args);
}

sub _request_name {
    my ($self, $request) = @_;
    return $request->resource
        if defined $request->resource && length $request->resource;
    return $request->path;
}

sub _normalize_relative {
    my ($self, $name) = @_;
    $name = '' unless defined $name;
    return if $name =~ /\0/;
    return if $name =~ /\\/;

    $name =~ s{\A/+}{};
    $name =~ s{/+\z}{};
    return '' unless length $name;

    my @parts = split m{/+}, $name;
    return if grep { !length($_) || $_ eq '.' || $_ eq '..' } @parts;
    return File::Spec->catfile(@parts);
}

sub _is_inside_root {
    my ($self, $path) = @_;
    my $absolute = abs_path($path);
    return unless defined $absolute;
    my $relative = File::Spec->abs2rel($absolute, $self->root);
    return if $relative eq File::Spec->updir;
    return if $relative =~ m{\A\.\.(?:[\\/]|\z)};
    return $absolute;
}

sub _find_existing {
    my ($self, $name) = @_;
    my $relative = $self->_normalize_relative($name);
    return unless defined $relative;
    return $self->root if $relative eq '';

    my @parts = File::Spec->splitdir($relative);
    my $current = $self->root;

    for my $part (@parts) {
        my $candidate = File::Spec->catfile($current, $part);
        if (!-e $candidate && $self->case_insensitive) {
            opendir my $dh, $current or return;
            my ($match) = grep { lc($_) eq lc($part) } readdir $dh;
            closedir $dh;
            return unless defined $match;
            $candidate = File::Spec->catfile($current, $match);
        }
        return unless -e $candidate;
        $current = $candidate;
    }

    return $self->_is_inside_root($current);
}

sub _path_for_write {
    my ($self, $name) = @_;
    my $relative = $self->_normalize_relative($name);
    return unless defined $relative && length $relative;

    my ($volume, $directories, $file) = File::Spec->splitpath($relative);
    return unless length $file;

    my $parent_relative = File::Spec->catpath($volume, $directories, '');
    $parent_relative =~ s{[\\/]\z}{};
    my $parent = length $parent_relative
        ? $self->_find_existing($parent_relative)
        : $self->root;
    return unless defined $parent && -d $parent;

    my $path = File::Spec->catfile($parent, $file);
    my $parent_absolute = $self->_is_inside_root($parent);
    return unless $parent_absolute;
    return $path;
}

sub _entry_allowed {
    my ($self, $name, $path) = @_;
    return 0 if $name =~ /\A\./;

    if (-d $path) {
        return $self->include_dirs ? 1 : 0;
    }
    return 0 unless -f $path;

    if (ref($self->filter) eq 'CODE') {
        return $self->filter->($name, $path, $self) ? 1 : 0;
    }

    if ($self->profile eq 'petdisk-max') {
        return $name =~ /\.(?:prg|seq|d64)\z/i ? 1 : 0;
    }

    if ($self->profile eq 'meatloaf') {
        return 0 if $name =~ /\.(?:html?|php)\z/i;
        return 0 if lc($name) eq 'api' || lc($name) eq 'web.config';
    }

    return 1;
}

sub _entry_type {
    my ($self, $name, $path) = @_;
    return 'DIR' if -d $path;
    return uc($1) if $name =~ /\.([^.]+)\z/;
    return 'PRG';
}

sub directory_entries {
    my ($self, $name) = @_;
    my $directory = $self->_find_existing($name);
    return unless defined $directory && -d $directory;

    opendir my $dh, $directory or return;
    my @names = sort { lc($a) cmp lc($b) } readdir $dh;
    closedir $dh;

    my @entries;
    for my $entry_name (@names) {
        my $path = File::Spec->catfile($directory, $entry_name);
        my $safe_path = $self->_is_inside_root($path);
        next unless defined $safe_path;
        next unless $self->_entry_allowed($entry_name, $safe_path);
        $path = $safe_path;

        my $relative = File::Spec->abs2rel($path, $self->root);
        push @entries, PETSGI::Directory::Entry->new(
            name   => $entry_name,
            path   => $relative,
            type   => $self->_entry_type($entry_name, $path),
            size   => -f $path ? (-s $path) : 0,
            is_dir => -d $path,
        );
    }

    return @entries;
}

sub directory_names {
    my ($self, $name) = @_;
    return map { uc($_->name) } $self->directory_entries($name || '');
}

sub _directory {
    my ($self, $request) = @_;
    my $name = defined $request->path ? $request->path : '';
    my $directory = $self->_find_existing($name);
    return PETSGI::Response->error(404)
        unless defined $directory && -d $directory;

    my @entries = $self->directory_entries($name);
    return PETSGI::Response->directory(\@entries,
        metadata => {
            title => $self->title,
            path  => $name,
        },
    );
}

sub _time_bytes {
    return strftime("%Y-%m-%d %H:%M:%S\n", gmtime);
}

sub _stat {
    my ($self, $request) = @_;
    my $name = $self->_request_name($request);
    return PETSGI::Response->stat(20, filename => 'TIME')
        if defined $name && uc($name) eq 'TIME';

    my $path = $self->_find_existing($name);
    return PETSGI::Response->error(404) unless defined $path && -f $path;
    return PETSGI::Response->stat(-s $path, filename => $name);
}

sub _read {
    my ($self, $request) = @_;
    my $name = $self->_request_name($request);

    if (defined $name && uc($name) eq 'TIME') {
        return PETSGI::Response->bytes(_time_bytes(), filename => 'TIME');
    }

    my $path = $self->_find_existing($name);
    return PETSGI::Response->error(404) unless defined $path && -f $path;

    open my $fh, '<:raw', $path or return PETSGI::Response->error(500);
    my $start = $request->start || 0;
    seek($fh, $start, 0) or do {
        close $fh;
        return PETSGI::Response->error(500);
    };

    my $bytes = '';
    if (defined $request->end && $request->end > 0) {
        my $length = $request->end - $start;
        if ($length < 0) {
            close $fh;
            return PETSGI::Response->error(400);
        }
        read $fh, $bytes, $length;
    }
    else {
        local $/;
        $bytes = <$fh>;
        $bytes = '' unless defined $bytes;
    }
    close $fh;

    return PETSGI::Response->bytes($bytes, filename => $name);
}

sub _resolve {
    my ($self, $request) = @_;
    my $name = $self->_request_name($request);
    my $path = $self->_find_existing($name);
    return PETSGI::Response->error(404) unless defined $path;

    return $self->_directory($request->clone_with(
        operation => 'DIRECTORY',
        path      => $name,
    )) if -d $path;

    return $self->_read($request->clone_with(
        operation => 'READ',
        resource  => $name,
    ));
}

sub _write {
    my ($self, $request) = @_;
    if ($self->read_only) {
        # Preserve the legacy PETdisk MAX acknowledgement. Meatloaf clients
        # inspect the HTTP status and need an explicit refusal.
        return $request->binding eq 'meatloaf'
            ? PETSGI::Response->error(405)
            : PETSGI::Response->empty;
    }

    my $name = $self->_request_name($request);
    return PETSGI::Response->error(400)
        unless defined $name && length $name;

    if ($request->operation eq 'UPDATE') {
        my $path = $self->_find_existing($name);
        return PETSGI::Response->error(404) unless defined $path && -f $path;
        return PETSGI::Response->error(400)
            unless defined $request->end && $request->end >= $request->start;

        my $length = $request->end - $request->start;
        my $data = substr($request->body, 0, $length);
        open my $fh, '+<:raw', $path or return PETSGI::Response->error(500);
        flock($fh, LOCK_EX) or do {
            close $fh;
            return PETSGI::Response->error(500);
        };
        seek($fh, $request->start, 0) or do {
            close $fh;
            return PETSGI::Response->error(500);
        };
        print {$fh} $data or do {
            close $fh;
            return PETSGI::Response->error(500);
        };
        close $fh;
        return PETSGI::Response->empty;
    }

    my $path;
    if ($request->operation eq 'APPEND') {
        $path = $self->_find_existing($name) || $self->_path_for_write($name);
    }
    else {
        $path = $self->_path_for_write($name);
    }
    return PETSGI::Response->error(400) unless defined $path;

    my $mode = $request->operation eq 'APPEND' ? '>>:raw' : '>:raw';
    open my $fh, $mode, $path or return PETSGI::Response->error(500);
    flock($fh, LOCK_EX) or do {
        close $fh;
        return PETSGI::Response->error(500);
    };
    print {$fh} $request->body or do {
        close $fh;
        return PETSGI::Response->error(500);
    };
    close $fh;
    return PETSGI::Response->empty;
}

1;

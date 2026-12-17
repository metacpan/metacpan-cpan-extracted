package RO::Crate::CLI;
use v5.14;
use strict;
use warnings;
use Getopt::Long qw(GetOptionsFromArray);
use Path::Tiny qw(path);
use RO::Crate;
use RO::Crate::Bio qw(detect annotate);

our $VERSION = '0.0.1';

# ---------------------------------------------------------------------------
# Single-dispatcher command-line front end for RO::Crate:
#
#   rocrate init      create a new crate
#   rocrate add       add file(s) to a crate
#   rocrate person    add a person (optionally as author)
#   rocrate validate  check a crate
#   rocrate describe  human-readable summary
#   rocrate json      print the metadata (whole crate or one entity)
#   rocrate zip       package a crate directory into a .zip
# ---------------------------------------------------------------------------

my %COMMANDS = (
    init     => \&cmd_init,
    add      => \&cmd_add,
    person   => \&cmd_person,
    validate => \&cmd_validate,
    describe => \&cmd_describe,
    info     => \&cmd_describe,
    json     => \&cmd_json,
    zip      => \&cmd_zip,
    help     => \&cmd_help,
    version  => \&cmd_version,
);

sub run {
    my ($class, @argv) = @_;
    my $cmd = shift @argv;
    $cmd = 'help' unless defined $cmd && length $cmd;
    $cmd =~ s/^--?//;                       # tolerate `rocrate --help`
    $cmd = 'help'    if $cmd eq 'h';
    $cmd = 'version' if $cmd eq 'V';

    my $handler = $COMMANDS{$cmd};
    unless ($handler) {
        err("unknown command '$cmd'");
        cmd_help();
        return 2;
    }
    my $rc = eval { $handler->(@argv) };
    if (my $e = $@) {
        chomp(my $msg = "$e");
        err($msg);
        return 1;
    }
    return $rc // 0;
}

# --- output helpers -------------------------------------------------------

sub _color_ok {
    return 0 if $ENV{NO_COLOR};
    return 0 unless -t STDOUT;
    return 1;
}
sub _c {
    my ($code, $text) = @_;
    return $text unless _color_ok();
    return "\e[${code}m${text}\e[0m";
}
sub bold  { _c('1',  $_[0]) }
sub green { _c('32', $_[0]) }
sub yellow{ _c('33', $_[0]) }
sub red   { _c('31', $_[0]) }
sub dim   { _c('2',  $_[0]) }

sub info { print STDERR green('==> ') . "$_[0]\n" }
sub warn_ { print STDERR yellow('warning: ') . "$_[0]\n" }
sub err  { print STDERR red('error: ') . "$_[0]\n" }

# Resolve the crate directory from -C/--dir (default '.').
sub _crate_dir {
    my ($dir) = @_;
    $dir //= '.';
    my $p = path($dir);
    die "not a directory: $dir\n" unless $p->is_dir;
    return $p;
}

# --- init -----------------------------------------------------------------

sub cmd_init {
    my (@argv) = @_;
    my %o = (license => undef, version => '1.1');
    my @authors;
    GetOptionsFromArray(\@argv,
        'name=s'        => \$o{name},
        'description=s'  => \$o{description},
        'license=s'     => \$o{license},
        'date=s'        => \$o{date},
        'spec-version=s'=> \$o{version},
        'author=s'      => \@authors,
        'scan'          => \$o{scan},
        'force'         => \$o{force},
        'help|h'        => \$o{help},
    ) or die "bad options for 'init'\n";
    return _usage_init() if $o{help};

    my $dir = path(shift @argv // '.');
    $dir->mkpath unless $dir->is_dir;
    my $meta = $dir->child(RO::Crate::METADATA_FILE);
    die "crate already exists at $meta (use --force to overwrite)\n"
        if $meta->is_file && !$o{force};

    my $crate = RO::Crate->new(
        version     => $o{version},
        name        => $o{name}        // $dir->absolute->basename,
        description => $o{description}  // '',
        (defined $o{license}       ? (license       => $o{license}) : ()),
        (defined $o{date}          ? (datePublished => $o{date})    : ()),
    );

    for my $a (@authors) {
        my ($id, $name) = split /=/, $a, 2;
        my $p = $crate->add_person($id, (defined $name ? (name => $name) : ()));
        $crate->root->link(author => $p, multi => 1);
    }

    if ($o{scan}) {
        my $n = _scan_dir($crate, $dir);
        info("added $n file(s) found in $dir");
    }

    $crate->write($dir, with_size => 1);
    info("initialised RO-Crate in " . bold("$dir"));
    print "$meta\n";
    return 0;
}

sub _scan_dir {
    my ($crate, $dir) = @_;
    my $n = 0;
    my $iter = $dir->iterator({ recurse => 1 });
    while (my $f = $iter->()) {
        next unless $f->is_file;
        my $rel = $f->relative($dir)->stringify;
        next if $rel eq RO::Crate::METADATA_FILE || $rel eq RO::Crate::LEGACY_FILE;
        my $e = $crate->add_file($rel);
        annotate($e, "$f");
        $n++;
    }
    return $n;
}

# --- add ------------------------------------------------------------------

sub cmd_add {
    my (@argv) = @_;
    my %o = (dir => '.');
    GetOptionsFromArray(\@argv,
        'C|dir=s'    => \$o{dir},
        'checksum=s' => \$o{checksum},
        'no-detect'  => \$o{no_detect},
        'name=s'     => \$o{name},
        'format=s'   => \$o{format},
        'author=s'   => \$o{author},
        'help|h'     => \$o{help},
    ) or die "bad options for 'add'\n";
    return _usage_add() if $o{help};
    die "nothing to add (give one or more file paths)\n" unless @argv;

    my $dir   = _crate_dir($o{dir});
    my $crate = RO::Crate->load($dir);

    for my $arg (@argv) {
        my $src = path($arg);
        # Determine the file's path on disk and its crate-relative id.
        my ($disk, $id);
        if ($dir->child($arg)->exists) { $disk = $dir->child($arg); $id = $arg }
        elsif ($src->exists)           { $disk = $src; $id = _relative_id($src, $dir) }
        else { warn_("skipping '$arg': not found"); next }

        my %props;
        $props{name} = $o{name} if defined $o{name} && @argv == 1;
        if ($disk->is_dir) {
            $crate->add_dataset($id, %props);
            info("added dataset " . bold($id));
            next;
        }
        my $e = $crate->add_file($id, %props);
        unless ($o{no_detect}) { annotate($e, "$disk") }
        if (defined $o{format}) { $e->set(encodingFormat => $o{format}) }
        if (defined $o{author}) { $e->link(author => $o{author}, multi => 1) }
        info("added file " . bold($id) . ($e->get('encodingFormat') ? dim(' ['.(_fmt_label($e)).']') : ''));
    }

    $crate->write($dir, with_size => 1, ($o{checksum} ? (checksum => $o{checksum}) : ()));
    return 0;
}

sub _zip_file {
    my ($z, $path) = @_;
    open my $fh, '<:raw', "$path" or die "cannot read $path: $!\n";
    my $buf;
    while (read($fh, $buf, 1 << 20)) { $z->print($buf) }
    close $fh;
    return;
}

sub _fmt_label {
    my ($e) = @_;
    my $ef = $e->get('encodingFormat');
    return ref $ef eq 'ARRAY' ? ($ef->[0] // '') : (ref $ef ? '' : $ef);
}

sub _relative_id {
    my ($src, $dir) = @_;
    my $rel = eval { $src->absolute->relative($dir->absolute)->stringify };
    return (defined $rel && $rel !~ /^\.\./) ? $rel : $src->basename;
}

# --- person ---------------------------------------------------------------

sub cmd_person {
    my (@argv) = @_;
    my %o = (dir => '.');
    GetOptionsFromArray(\@argv,
        'C|dir=s'       => \$o{dir},
        'orcid|id=s'    => \$o{id},
        'name=s'        => \$o{name},
        'affiliation=s' => \$o{affiliation},
        'author'        => \$o{author},
        'help|h'        => \$o{help},
    ) or die "bad options for 'person'\n";
    return _usage_person() if $o{help};
    die "person needs --orcid/--id\n" unless defined $o{id};

    my $dir   = _crate_dir($o{dir});
    my $crate = RO::Crate->load($dir);
    my $p = $crate->add_person($o{id},
        (defined $o{name}        ? (name => $o{name}) : ()),
        (defined $o{affiliation} ? (affiliation => { '@id' => $o{affiliation} }) : ()),
    );
    $crate->root->link(author => $p, multi => 1) if $o{author};
    $crate->write($dir);
    info("added person " . bold($o{id}) . ($o{author} ? ' (author)' : ''));
    return 0;
}

# --- validate -------------------------------------------------------------

sub cmd_validate {
    my (@argv) = @_;
    my %o;
    GetOptionsFromArray(\@argv,
        'quiet|q'  => \$o{quiet},
        'strict'   => \$o{strict},
        'help|h'   => \$o{help},
    ) or die "bad options for 'validate'\n";
    return _usage_validate() if $o{help};

    my $target = shift @argv // '.';
    my $crate  = RO::Crate->load($target);
    my @issues = $crate->validate;

    my %n = (error => 0, warning => 0, notice => 0);
    for my $i (@issues) {
        $n{ $i->severity }++;
        next if $o{quiet} && $i->severity ne 'error';
        my $line = "$i";
        $line = red($line)    if $i->severity eq 'error';
        $line = yellow($line) if $i->severity eq 'warning';
        $line = dim($line)    if $i->severity eq 'notice';
        print "$line\n";
    }

    my $bad = $n{error} + ($o{strict} ? $n{warning} : 0);
    if ($bad == 0) {
        info(green("valid") . "  ($n{warning} warning(s), $n{notice} notice(s))");
        return 0;
    }
    err("$n{error} error(s), $n{warning} warning(s)");
    return 1;
}

# --- describe -------------------------------------------------------------

sub cmd_describe {
    my (@argv) = @_;
    my %o;
    GetOptionsFromArray(\@argv, 'help|h' => \$o{help}) or die "bad options\n";
    return _usage_describe() if $o{help};

    my $target = shift @argv // '.';
    my $crate  = RO::Crate->load($target);
    my $root   = $crate->root;

    printf "%s %s\n", bold('Name:'),        $root->get('name') // dim('(none)');
    printf "%s %s\n", bold('Description:'), $root->get('description') // dim('(none)');
    printf "%s %s\n", bold('License:'),     _scalar_or_id($root->get('license')) // dim('(none)');
    printf "%s %s\n", bold('Published:'),   $root->get('datePublished') // dim('(none)');
    printf "%s %s\n", bold('Spec:'),        $crate->version;

    my @authors = $root->resolve('author');
    if (@authors) {
        print bold("Authors:\n");
        printf "  - %s %s\n", ($_->get('name') // ''), dim('<' . $_->id . '>') for @authors;
    }

    my @data = $crate->data_entities;
    printf "%s %d data entit%s, %d contextual\n",
        bold('Contents:'), scalar(@data), (@data == 1 ? 'y' : 'ies'),
        scalar($crate->contextual_entities);
    for my $e (@data) {
        my $size = $e->get('contentSize');
        printf "  %s %s%s\n",
            ($e->has_type('Dataset') ? dim('d') : ' '),
            $e->id,
            (defined $size ? dim("  ${size} B") : ''). (_fmt_label($e) ? dim('  '._fmt_label($e)) : '');
    }
    return 0;
}

sub _scalar_or_id {
    my ($v) = @_;
    return undef unless defined $v;
    return $v->{'@id'} if ref $v eq 'HASH';
    return $v;
}

# --- json -----------------------------------------------------------------

sub cmd_json {
    my (@argv) = @_;
    my %o;
    GetOptionsFromArray(\@argv,
        'id=s'   => \$o{id},
        'help|h' => \$o{help},
    ) or die "bad options for 'json'\n";
    return _usage_json() if $o{help};

    my $target = shift @argv // '.';
    my $crate  = RO::Crate->load($target);
    if (defined $o{id}) {
        my $e = $crate->get_entity($o{id}) or die "no entity with \@id '$o{id}'\n";
        print JSON::PP->new->utf8->canonical->pretty->encode($e->as_jsonld);
    }
    else {
        print $crate->to_json;
    }
    return 0;
}

# --- zip ------------------------------------------------------------------

sub cmd_zip {
    my (@argv) = @_;
    my %o = (dir => '.');
    GetOptionsFromArray(\@argv,
        'C|dir=s'  => \$o{dir},
        'o|out=s'  => \$o{out},
        'help|h'   => \$o{help},
    ) or die "bad options for 'zip'\n";
    return _usage_zip() if $o{help};

    require IO::Compress::Zip;
    my $ziperr = do { no strict 'refs'; \${'IO::Compress::Zip::ZipError'} };

    my $dir = _crate_dir($o{dir});
    die "no ro-crate-metadata.json in $dir\n"
        unless $dir->child(RO::Crate::METADATA_FILE)->is_file;
    my $out = $o{out} // ($dir->absolute->basename . '.zip');

    # Collect files, metadata descriptor first (nice for consumers).
    my @files;
    my $iter = $dir->iterator({ recurse => 1 });
    while (my $f = $iter->()) { push @files, $f if $f->is_file }
    die "crate is empty\n" unless @files;
    @files = sort {
        ($b->basename eq RO::Crate::METADATA_FILE) <=> ($a->basename eq RO::Crate::METADATA_FILE)
            || "$a" cmp "$b"
    } @files;

    # Build one multi-member archive via the streaming OO interface; the
    # repeated zip(Append=>1) form produces a malformed central directory.
    my $first = shift @files;
    my $z = IO::Compress::Zip->new("$out",
        Name => $first->relative($dir)->stringify)
        or die "zip failed: $$ziperr\n";
    _zip_file($z, $first);
    for my $f (@files) {
        $z->newStream(Name => $f->relative($dir)->stringify)
            or die "zip failed: $$ziperr\n";
        _zip_file($z, $f);
    }
    $z->close or die "zip failed: $$ziperr\n";
    info("wrote " . bold($out) . dim('  (' . (scalar(@files) + 1) . ' files)'));
    print "$out\n";
    return 0;
}

# --- help / version -------------------------------------------------------

sub cmd_version {
    print "rocrate $VERSION (RO::Crate $RO::Crate::VERSION)\n";
    return 0;
}

sub cmd_help {
    print <<"USAGE";
@{[ bold('rocrate') ]} - build and inspect RO-Crates (FAIR data packages)

@{[ bold('usage:') ]} rocrate <command> [options]

@{[ bold('commands:') ]}
  init [DIR]        create a new crate (--name --description --license
                    --author ID=Name --scan --force)
  add FILE...       add file(s)/dir(s) to a crate (-C DIR --checksum sha256
                    --no-detect --author ID)
  person            add a person (--orcid ID --name "..." --author)
  validate [DIR]    check a crate (--strict --quiet)
  describe [DIR]    human-readable summary (alias: info)
  json [DIR]        print metadata, whole crate or one --id ENTITY
  zip [DIR]         package a crate directory into a .zip (-o OUT)
  version           print version
  help              this message

Each command accepts -h/--help. See `perldoc RO::Crate`.
USAGE
    return 0;
}

sub _usage_init { print "usage: rocrate init [DIR] --name NAME --description TEXT --license URL\n".
    "                   [--author ID=Name ...] [--date YYYY-MM-DD] [--scan] [--force]\n"; 0 }
sub _usage_add { print "usage: rocrate add FILE... [-C DIR] [--checksum sha256|sha512|md5]\n".
    "                  [--no-detect] [--name NAME] [--format MIME] [--author ID]\n"; 0 }
sub _usage_person { print "usage: rocrate person --orcid ID [--name NAME] [--affiliation ID] [--author] [-C DIR]\n"; 0 }
sub _usage_validate { print "usage: rocrate validate [DIR] [--strict] [--quiet]\n"; 0 }
sub _usage_describe { print "usage: rocrate describe [DIR]\n"; 0 }
sub _usage_json { print "usage: rocrate json [DIR] [--id ENTITY_ID]\n"; 0 }
sub _usage_zip { print "usage: rocrate zip [-C DIR] [-o OUT.zip]\n"; 0 }

1;

__END__

=head1 NAME

RO::Crate::CLI - implementation of the C<rocrate> command-line tool

=head1 SYNOPSIS

    rocrate init my_crate --name "My dataset" --license CC-BY-4.0
    rocrate add results/variants.vcf -C my_crate --checksum sha256
    rocrate person --orcid https://orcid.org/0000-0002-1825-0097 --name "J. Carberry" --author -C my_crate
    rocrate validate my_crate
    rocrate describe my_crate
    rocrate zip -C my_crate -o my_crate.zip

=head1 DESCRIPTION

Dispatches the C<rocrate> subcommands. All behaviour is exposed through
L<RO::Crate>, so anything the CLI does can also be done from a script. The
command-line interface itself is documented in L<rocrate>; this page covers the
programmatic entry point.

=head1 METHODS

=over 4

=item RO::Crate::CLI->run(@argv)

Parses C<@argv> (the first element selects the subcommand) and runs it, returning
a process exit code: C<0> on success, C<1> on a run-time error, C<2> for an
unknown command. This is the single entry point used by the C<rocrate> script.

=back

=head1 COMMANDS

Each maps to a C<cmd_*> handler and accepts C<-h>/C<--help>:

=over 4

=item init [DIR]

Create a new crate (C<--name>, C<--description>, C<--license>, C<--author>
C<ID=Name>, C<--date>, C<--spec-version>, C<--scan>, C<--force>).

=item add FILE...

Add file(s) or directories to a crate (C<-C>/C<--dir>, C<--checksum>,
C<--no-detect>, C<--name>, C<--format>, C<--author>).

=item person

Add a person, optionally as an author (C<--orcid>/C<--id>, C<--name>,
C<--affiliation>, C<--author>, C<-C>).

=item validate [DIR]

Check a crate's structure (C<--strict>, C<--quiet>).

=item describe [DIR]

Print a human-readable summary (alias: C<info>).

=item json [DIR]

Print the metadata, either the whole crate or one entity (C<--id>).

=item zip [DIR]

Package a crate directory into a C<.zip> (C<-C>, C<-o>/C<--out>).

=item version

=item help

Print the version banner, or the usage summary.

=back

=head1 SEE ALSO

L<rocrate>, L<RO::Crate>.

=head1 AUTHOR

Andrea Telatin <andrea.telatin@quadram.ac.uk>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Quadram Institute Bioscience

This library is free software; you may redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file included with this
distribution for the full text.

=cut

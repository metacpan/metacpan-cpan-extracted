package Perl::Critic::Distribution 0.011;

# ABSTRACT: Parse a distribution once, for every policy that needs all of it.

use 5.014;

use strict;
use warnings FATAL => 'all';

no autovivification;

use re '/aa';

use English qw{ -no_match_vars };
use Readonly;

use Config                 ();
use Cwd                    ();
use Cpanel::JSON::XS       ();
use File::Basename         ();
use File::Find             ();
use File::Path             ();
use File::Slurper          ();
use File::Slurper::Temp    ();
use File::Spec             ();
use Digest::SHA            ();
use List::Util             ();
use IO::Compress::Gzip     ();
use IO::Uncompress::Gunzip ();
use PPI                    ();
use Scalar::Util           ();
use Time::HiRes            ();

use Perl::Critic::Utils qw{ all_perl_files };


# One object per distribution root and cache directory, for the life of the
# process.  our, so that a test can empty it and read the cache on disk as a
# new process does.
our %FOR;

# The collectors registered in this process, by name.  our for the same
# reason.
our %COLLECTORS;

# What use_document was given, by the absolute path of the file: the content,
# its stamp, and the PPI::Document once it is parsed.  our for the same
# reason.
our %DOCUMENT;

# The directories that perl installs modules to.  our, so that a test can
# name a directory of its own.
our @INSTALL_DIRS = grep { ( $_ // q{} ) ne q{} } @Config::Config{qw{ privlibexp archlibexp sitelibexp sitearchexp vendorlibexp vendorarchexp }};

# Runs the collector jobs of a refresh, as the POD of runner says.  our, so that a
# test can count the jobs.
our $RUNNER = \&run_serially;

# Counts the documents given to use_document, so that each has a stamp of its own.
# The stamp also names the process, since a stash with such stamps in it can
# reach the cache, and the next process counts from zero.
my $documents_given = 0;

Readonly::Array my @AREAS => qw{ bin lib t xt };

# The part that each directory of blib/ holds a copy of.
Readonly::Hash my %BLIB_AREA => ( lib => 'lib', script => 'bin' );

Readonly::Array my @DIST_MARKERS => qw{ dist.ini Makefile.PL Build.PL META.json META.yml cpanfile .git };

# Change it when what the cache holds changes shape.
Readonly::Scalar my $CACHE_FORMAT => 1;

Readonly::Scalar my $CACHE_NAME => 'perl-critic-distribution';

Readonly::Array my @CALLED_BY_PERL => qw{
  BEGIN END INIT CHECK UNITCHECK AUTOLOAD DESTROY import unimport CLONE CLONE_SKIP
  BUILD BUILDARGS DEMOLISH FOREIGNBUILDARGS
  TIESCALAR TIEARRAY TIEHASH TIEHANDLE FETCH STORE FETCHSIZE STORESIZE EXTEND
  EXISTS DELETE CLEAR PUSH POP SHIFT UNSHIFT SPLICE FIRSTKEY NEXTKEY SCALAR UNTIE
  PRINT PRINTF WRITE READ READLINE GETC CLOSE OPEN BINMODE EOF FILENO SEEK TELL
};

# What the files in the cache directory are named.
Readonly::Scalar my $CACHE_FILE_RX => qr/\A [[:xdigit:]]{40} [.]json[.]gz \z/xs;

my $cache_path = sub {
    my ($self) = @_;

    return if !defined $self->{cache_dir};
    return File::Spec->catfile( $self->{cache_dir}, Digest::SHA::sha1_hex( $self->{root} ) . '.json.gz' );
};

# The format of the cache and the stamp of this file.  A cache made by another
# version of this module, or by this one before an edit, has a different key.
my $cache_key = sub {
    return join q{/}, $CACHE_FORMAT, __PACKAGE__->stamp(__FILE__) // q{};
};

# The cache on disk, or undef when there is none that this version can use.
# A cache that is not there fails to read, like one that is unreadable.
my $read_cache = sub {
    my ($self) = @_;

    my $path = $self->$cache_path() or return;
    my $read = eval {
        my $gz = File::Slurper::read_binary($path);
        IO::Uncompress::Gunzip::gunzip( \$gz => \my $json ) or return;
        Cpanel::JSON::XS->new->decode($json);
    };
    return if ref $read ne 'HASH' || ( $read->{key} // q{} ) ne $cache_key->() || ref $read->{files} ne 'HASH';
    return $read;
};

# Replaces the file whole, so a reader never sees half of it.  A cache that
# cannot be written costs the next run a parse, and nothing else.
my $write_cache = sub {
    my ($self) = @_;

    my $path = $self->$cache_path() or return;

    # A file read from a document is written as it was on disk, or not at all.
    my $held  = $self->{files};
    my %files = ( ( map { $_ => $held->{$_} } grep { !$held->{$_}{from_document} } keys %$held ), %{ $self->{saved} } );
    my $json  = Cpanel::JSON::XS->new->canonical->encode( { key => $cache_key->(), root => $self->{root}, files => \%files, stash => $self->{saved_stash} } );

    # The root goes in the gzip header too, so that the pruning below can read
    # it without decompressing the file.
    IO::Compress::Gzip::gzip( \$json => \my $gz, Comment => $self->{root} ) or return;

    File::Path::make_path( $self->{cache_dir}, { error => \my $errors } );
    return if @$errors;

    eval { File::Slurper::Temp::write_binary( $path, $gz ); 1 } or return;

    # Removes the cache of each root that is gone, such as a deleted checkout.
    # A file whose header cannot be read is removed too, since nothing can read
    # it either.
    my $dir = $self->{cache_dir};
    File::Find::find(
        {
            no_chdir => 1,
            wanted   => sub {
                $File::Find::prune = 1 if -d $File::Find::name && $File::Find::name ne $dir;
                return                 if File::Basename::basename($File::Find::name) !~ m/$CACHE_FILE_RX/xs;

                my $z      = IO::Uncompress::Gunzip->new($File::Find::name);
                my $header = $z && $z->getHeaderInfo();
                $z->close() if $z;
                my $root = ref $header eq 'HASH' ? $header->{Comment} : undef;
                unlink $File::Find::name if !defined $root || !-d $root;
            },
        },
        $dir
    );
    return 1;
};

# Brings what each registered collector returned up to date, for each file of
# the distribution: from this object, then from the cache on disk, and by
# parsing what neither has.  Each file is parsed at most once, whatever number
# of collectors need it.
my $refresh = sub {
    my ($self) = @_;

    # Every registered collector, at its version, already has data for every
    # file, in this process.
    return if $self->{files} && !List::Util::any { ( $self->{current}{$_} // q{} ) ne $COLLECTORS{$_}{version} } keys %COLLECTORS;

    my $cache = $self->{files} ? { files => $self->{files} } : $self->$read_cache() // {};

    my $cached = $cache->{files} // {};
    my $saved  = $self->{saved}  // {};
    my ( %now, %saved_now );
    my $changed = 0;

    my @files;
    foreach my $area (@AREAS) {
        my $path = File::Spec->catdir( $self->{root}, $area );
        push @files, map { [ $_, $area ] } sort( all_perl_files($path) ) if -d $path;
    }

    # A document for a file that is not on disk yet, such as a new buffer.
    foreach my $file ( sort keys %DOCUMENT ) {
        next if -e $file;
        my ( $root, $area ) = $self->root_of($file);
        push @files, [ $file, $area ] if defined $root && $root eq $self->{root};
    }

    # Each job runs collectors on one file and returns what each returned, by
    # name, or undef when PPI cannot parse the file.  A document is parsed here
    # and gets a job for each collector, because the runner can share one parse
    # among its workers.  A file on disk gets one job, which parses it once.
    my ( @jobs, @job_file );
    foreach my $found (@files) {
        my ( $file, $area ) = @$found;
        my $document = $DOCUMENT{$file};
        my $stamp    = $document ? $document->{stamp} : $self->stamp($file) // next;

        # What this file was on disk, while a document stands in for it, so
        # that the cache can go on holding it.  When the document is gone,
        # that is what the file is again, if its stamp still says so.
        my $entry     = $cached->{$file};
        my $from_disk = ref $entry eq 'HASH' && !$entry->{from_document};
        if ($document) {
            $saved_now{$file} = $from_disk ? $entry : $saved->{$file};
            delete $saved_now{$file} if !$saved_now{$file};
        }
        elsif ( !$from_disk ) {
            $entry = $saved->{$file};
        }

        if ( ref $entry ne 'HASH' || ( $entry->{stamp} // q{} ) ne $stamp || ref $entry->{collected} ne 'HASH' ) {
            $entry = { stamp => $stamp, area => $area, collected => {} };
            $entry->{from_document} = 1 if $document;
            $changed ||= !$document;
        }

        # The collectors that have nothing for this file, at their version.
        my @needed = grep {
            my $held = $entry->{collected}{$_};
            !( ref $held eq 'HASH' && exists $held->{data} && ( $held->{version} // q{} ) eq $COLLECTORS{$_}{version} )
        } sort keys %COLLECTORS;

        $now{$file} = $entry;
        next if !@needed;

        if ($document) {
            my $ppi = $document->{ppi} //= PPI::Document->new( \$document->{source} );
            foreach my $name (@needed) {
                push @jobs,     sub { return $ppi && { $name => $COLLECTORS{$name}{collect}->( $ppi, $file, $area ) } };
                push @job_file, $file;
            }
        }
        else {
            push @jobs, sub {
                my $ppi = PPI::Document->new($file) or return;
                my %got;
                foreach my $name (@needed) {
                    $got{$name} = $COLLECTORS{$name}{collect}->( $ppi, $file, $area );
                }
                return \%got;
            };
            push @job_file, $file;
        }
    }

    # Not kept, so a file that PPI cannot read is tried again by the next
    # process, as it would be with no cache.
    my $results = @jobs ? $RUNNER->( \@jobs ) : [];
    my %unread;
    foreach my $i ( 0 .. $#jobs ) {
        my $file = $job_file[$i];
        my $got  = $results->[$i];
        if ( ref $got ne 'HASH' ) {
            $unread{$file} = 1;
            next;
        }
        $now{$file}{collected}{$_} = { version => $COLLECTORS{$_}{version}, data => $got->{$_} } for keys %$got;
        $changed ||= !$DOCUMENT{$file};
    }

    # One key at a time, because an empty slice here makes the target of a //=
    # in the caller read-only.
    delete $now{$_} for keys %unread;

    # A file in the cache that is gone is a change too.
    $changed ||= List::Util::any { !$now{$_} && !( ref $cached->{$_} eq 'HASH' && $cached->{$_}{from_document} ) } keys %$cached;

    $self->{files} = \%now;
    $self->{saved} = \%saved_now;
    if ( !$self->{saved_stash} ) {
        $self->{saved_stash} = ref $cache->{stash} eq 'HASH' ? $cache->{stash} : {};
        $self->{stash}       = { %{ $self->{saved_stash} } };
    }
    $self->{current}   = { map { $_ => $COLLECTORS{$_}{version} } keys %COLLECTORS };
    $self->{refreshed} = 1;

    $self->$write_cache() if $changed;
    return;
};


sub register {
    my ( $class, %opts ) = @_;

    my $name = $opts{name};
    die "A collector needs a name\n"                            if ( $name // q{} ) eq q{};
    die "The collector $name needs collect, a code reference\n" if ref $opts{collect} ne 'CODE';

    $COLLECTORS{$name} = { version => $opts{version} // q{}, collect => $opts{collect}, stash_checks_stamps => !!$opts{stash_checks_stamps} };
    return $name;
}


sub stamp {
    my ( $class, $file ) = @_;

    my @st = Time::HiRes::stat($file) or return;
    return join q{:}, @st[ 0, 1, 7 ], map { sprintf '%.9f', $_ } @st[ 9, 10 ];
}


sub root_of {
    my ( $class, $file ) = @_;

    return if !defined $file;
    my $path = Cwd::abs_path($file) // return;

    my ( $volume, $directories ) = File::Spec->splitpath($path);
    my @dirs = File::Spec->splitdir($directories);
    pop @dirs while @dirs && $dirs[-1] eq q{};

    my %area = map { $_ => 1 } @AREAS;
    my @fallback;
    foreach my $depth ( reverse 0 .. $#dirs ) {
        my $ancestor = File::Spec->catpath( $volume, File::Spec->catdir( @dirs[ 0 .. $depth ] ), q{} );
        my $area     = $depth < $#dirs && $area{ $dirs[ $depth + 1 ] } ? $dirs[ $depth + 1 ] : undef;
        $area //= $BLIB_AREA{ $dirs[ $depth + 2 ] } if $depth + 1 < $#dirs && $dirs[ $depth + 1 ] eq 'blib';

        my $marked = 0;
        foreach my $marker (@DIST_MARKERS) {
            $marked = -e File::Spec->catfile( $ancestor, $marker ) and last;
        }

        if ($marked) {
            return if !defined $area;
            return ( $ancestor, $area );
        }
        @fallback = ( $ancestor, $area ) if !@fallback && defined $area;
    }

    # Above an installed module, the fallback is the whole library.
    my $separator = quotemeta $Config::Config{path_sep};
    foreach my $dir ( grep { $_ ne q{} } @INSTALL_DIRS, split /$separator/xs, $ENV{PERL5LIB} // q{} ) {
        my $real = Cwd::abs_path($dir) // next;
        return if index( $path, File::Spec->catfile( $real, q{} ) ) == 0;
    }
    return @fallback;
}


sub default_cache_dir {
    my $base = $ENV{XDG_CACHE_HOME} || ( $ENV{HOME} && File::Spec->catdir( $ENV{HOME}, '.cache' ) ) or return;
    return File::Spec->catdir( $base, $CACHE_NAME );
}


sub for_file {
    my ( $class, $file, %opts ) = @_;

    my ($root) = $class->root_of($file) or return;
    my $cache_dir = $class->default_cache_dir();
    if ( exists $opts{cache} ) {
        $cache_dir = !$opts{cache} ? undef : ( $opts{cache_dir} // q{} ) eq q{} ? $cache_dir : $opts{cache_dir};
    }
    elsif ( exists $opts{cache_dir} ) {
        $cache_dir = $opts{cache_dir};
    }

    return $FOR{ join "\0", $root, $cache_dir // q{} } //= bless { root => $root, cache_dir => $cache_dir }, $class;
}


sub use_document {
    my ( $class, $file, $content ) = @_;

    die "use_document needs the name of a file\n" if !defined $file;
    my $is_ppi = Scalar::Util::blessed($content) && $content->isa('PPI::Document');
    die "The content of $file must be a PPI::Document or a string of source\n" if ref $content && !$is_ppi;

    my $path = Cwd::abs_path($file) // return;
    if ( defined $content ) {
        $DOCUMENT{$path} = { stamp => join( q{:}, 'document', $PROCESS_ID, $BASETIME, ++$documents_given ), ( $is_ppi ? 'ppi' : 'source' ) => $content };
    }
    else {
        delete $DOCUMENT{$path};
    }

    delete $_->{current} for values %FOR;
    return $path;
}


sub document_of {
    my ( $class, $file ) = @_;

    my $path = defined $file ? Cwd::abs_path($file) : undef;
    return if !defined $path;
    my $document = $DOCUMENT{$path} or return;
    return $document->{ppi};
}


sub has_document {
    my ( $class, $file ) = @_;

    my $path = defined $file ? Cwd::abs_path($file) : undef;
    return !!( defined $path && $DOCUMENT{$path} );
}


sub root {
    my ($self) = @_;
    return $self->{root};
}


sub collected {
    my ( $self, $name ) = @_;

    die "No collector is registered as $name\n" if !$COLLECTORS{$name};
    $self->$refresh();

    my $files = $self->{files};
    return { map { $_ => $files->{$_}{collected}{$name}{data} } keys %$files };
}


sub collected_from {
    my ( $self, $name, $doc ) = @_;

    die "No collector is registered as $name\n" if !$COLLECTORS{$name};
    my $file = $doc->filename()     // return;
    my $path = Cwd::abs_path($file) // return;
    my $held = $DOCUMENT{$path}{ppi} or return;
    return if Scalar::Util::refaddr($held) != Scalar::Util::refaddr( $doc->ppi_document() );

    $self->$refresh();
    my $entry = $self->{files}{$path} or return;
    return $entry->{collected}{$name}{data};
}


sub load_cache {
    my ($self) = @_;

    return 0 if $self->{refreshed};
    my $cache = $self->$read_cache() or return 0;
    $self->{files}       = $cache->{files};
    $self->{saved_stash} = ref $cache->{stash} eq 'HASH' ? $cache->{stash} : {};
    $self->{stash}       = { %{ $self->{saved_stash} } };
    return 1;
}


sub runner {
    my ( $class, $runner ) = @_;

    if ( @_ > 1 ) {
        die "The runner must be a code reference\n" if ref $runner ne 'CODE';
        $RUNNER = $runner;
    }
    return $RUNNER;
}


sub run_serially {
    my ($jobs) = @_;

    my @results;
    foreach my $job (@$jobs) {
        push @results, scalar $job->();
    }
    return \@results;
}


sub area_of {
    my ( $self, $file ) = @_;

    $self->$refresh();
    my $entry = $self->{files}{$file} or return;
    return $entry->{area};
}


sub stamp_of {
    my ( $self, $file ) = @_;

    $self->$refresh();
    my $entry = $self->{files}{$file} or return;
    return $entry->{stamp};
}


sub stash {
    my ( $self, $name ) = @_;

    die "No collector is registered as $name\n" if !$COLLECTORS{$name};
    $self->$refresh();

    my $kept = $self->{stash}{$name};
    return if ref $kept ne 'HASH' || ( $kept->{version} // q{} ) ne $COLLECTORS{$name}{version};
    return $kept->{data};
}


sub keep {
    my ( $self, $name, $data ) = @_;

    die "No collector is registered as $name\n" if !$COLLECTORS{$name};
    $self->$refresh();

    my $kept = { version => $COLLECTORS{$name}{version}, data => $data };
    $self->{stash}{$name} = $kept;

    # A stash can be worked out from a document, so it stays in this process,
    # unless its stamps say which parts came from one.
    return 0 if !$COLLECTORS{$name}{stash_checks_stamps} && List::Util::any { $_->{from_document} } values %{ $self->{files} };

    $self->{saved_stash}{$name} = $kept;
    return $self->$write_cache();
}


sub policy_parameters {
    return (
        {
            name           => 'cache',
            description    => 'Keep what was read of each distribution on disk between runs.',
            default_string => '1',
            behavior       => 'boolean',
        },
        {
            name           => 'cache_dir',
            description    => 'Where it is kept.  Empty means the default of Perl::Critic::Distribution.',
            default_string => q{},
            behavior       => 'string',
        },
    );
}


sub called_by_perl {
    return @CALLED_BY_PERL;
}


sub walk {
    my ( $class, $node, $visit, %context ) = @_;

    # Each frame is the children of a node, how far through them the walk is,
    # and the package and the sub there.  A loop and not recursion, because a deep
    # document would otherwise warn of deep recursion, which is fatal here.
    my @frames = ( [ [ $node->children() ], 0, $context{package} // 'main', $context{sub} ] );
    while (@frames) {
        my $frame = $frames[-1];
        my ( $children, $at, $package, $sub ) = @$frame;
        my $child = $children->[$at];
        if ( !defined $child ) {
            pop @frames;
            next;
        }
        $frame->[1]++;

        $visit->( $child, $package, $sub );

        if ( $child->isa('PPI::Statement::Package') ) {
            my ($block) = grep { $_->isa('PPI::Structure::Block') } $child->schildren();
            if ($block) {
                push @frames, [ [ $block->children() ], 0, $child->namespace(), $sub ];
            }
            else {
                $frame->[2] = $child->namespace();
            }
        }
        elsif ( $child->isa('PPI::Statement::Sub') && !$child->forward() ) {
            ( my $name = $child->name() ) =~ s/\A::/main::/xs;
            push @frames, [ [ $child->children() ], 0, $package, index( $name, '::' ) >= 0 ? $name : "${package}::$name" ];
        }
        elsif ( $child->isa('PPI::Node') ) {
            push @frames, [ [ $child->children() ], 0, $package, $sub ];
        }
    }
    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Perl::Critic::Distribution - Parse a distribution once, for every policy that needs all of it.

=head1 VERSION

version 0.011

=head1 SYNOPSIS

    package Perl::Critic::Policy::Something;
    use parent qw{Perl::Critic::Policy};
    use Perl::Critic::Distribution;

    sub initialize_if_enabled {
        my ( $self, $config ) = @_;
        Perl::Critic::Distribution->register(
            name    => __PACKAGE__,
            version => Perl::Critic::Distribution->stamp(__FILE__),
            collect => sub {
                my ( $ppi, $file, $area ) = @_;
                return { subs => [ map { $_->name } @{ $ppi->find('PPI::Statement::Sub') || [] } ] };
            },
        );
        return $self->SUPER::initialize_if_enabled($config);
    }

    sub violates {
        my ( $self, $elem, $doc ) = @_;
        my $dist = Perl::Critic::Distribution->for_file( $doc->filename ) or return;
        my $all  = $dist->collected(__PACKAGE__);    # { $file => what collect returned }
        ...
    }

=head1 DESCRIPTION

L<Perl::Critic::Document> is what a policy knows about one file.  Some
questions need the whole distribution: whether anything calls a sub, or what a
sub in another file returns.  A policy that asks such a question has to parse
every file of the distribution, and two such policies parse every file twice.

This module parses each file once per process, and hands the parsed document
to every collector that is registered.  A collector is a sub that a policy
registers.  It reads the L<PPI::Document> and returns what the policy needs
from that file as plain data, which JSON can hold.  The policy then asks for
what its collector returned, for every file.

The files are the Perl files under F<bin/>, F<lib/>, F<t/> and F<xt/> of the
distribution.  The distribution of a file is found as
L</root_of> says.

=head2 WHEN A COLLECTOR RUNS

Register a collector from C<initialize_if_enabled> in the policy.
Perl::Critic calls that for each enabled policy before it critiques the first
file, so a disabled policy adds no work, and every collector is registered
before the first policy asks for anything.  The first C<collected> call of a
process then parses each file once and runs every registered collector on it.

A collector that registers later, after a distribution was read, is filled in
on its first C<collected> call.  That walk parses each file again, and runs
only the collectors whose data is missing or stale.

=head2 THE CACHE ON DISK

An editor integration such as PerlNavigator starts a new process for every file
that it checks.  Without a cache, every such check parses the whole
distribution.

So what the collectors return is also kept on disk, one file for each
distribution, as JSON compressed with gzip.  For each file it holds a stamp of
the file: its device, inode, size, and modification and change times.  It also
holds what each collector returned, with the version of that collector.  A new
process reads the cache.  It parses only a file whose stamp differs, or a file
that lacks the data of a registered collector at its current version.  A file
that is gone drops out, and a new file is parsed.  The cache is written again
only when something changed.

The data of a collector that is not registered in this process is kept, as
long as the stamp of its file is the same, for the next process that registers
it.

The cache also records the stamp of this module's own file.  So a new version
of this module, or an edit to it, starts from an empty cache.

Each time a cache is written, the cache of each distribution whose root is
gone, such as a deleted checkout, is removed from the cache directory.  The
root is in the gzip header of each file, so this does not read the files
whole.

A cache that cannot be read, does not parse, or cannot be written is ignored,
and the distribution is read as though there were none.  A check never fails
because of the cache.

=head2 A FILE THAT IS OPEN IN AN EDITOR

An editor checks the text in its buffer, which can differ from the file on
disk.  It parses that text once, into the document that Perl::Critic checks.
Give that document to L</use_document> before the check.  Then the collectors
read that document for that file, and nothing parses the file again from disk.

What the collectors return for such a document stays in the process.  It is
not written to the cache, because the stamp of the file on disk does not
describe it.  The cache keeps what it had for the file, and the other files of
the distribution come from the cache as before.  So a check of a buffer
writes the cache only when another file changed on disk.  For the same reason,
C<keep> does not write the cache while a document is in use for a file of the
distribution.  A collector that registers with C<stash_checks_stamps> is the
exception: its stash says which file stamps it came from, so the next process
can tell which part to work out again.

=head2 CAVEATS

A distribution is read once per process for each set of collectors.  A file
that is edited after that is not seen again in that process, until the next
call of L</use_document> makes each distribution compare the stamps of its
files again.  L</THE CACHE ON DISK> is how the next process sees it.

Two policies that pass different C<cache_dir> values to C<for_file> get two
objects, and so two parses.  Leave C<cache_dir> to its default, or give each
policy the same one.

=head2 METHODS

=head3 register

    Perl::Critic::Distribution->register( name => $name, version => $version, collect => \&collect );

Registers a collector for every distribution of this process.  C<name> is the
key that C<collected> and C<stash> take, usually the package of the policy.
C<version> is any string, and a change to it runs the collector again on every
file.  The stamp of the policy's own file, from C<stamp>, changes whenever the
policy does.  C<collect> is called as C<< collect->( $ppi, $file, $area ) >>,
with the L<PPI::Document>, the absolute path of the file, and C<bin>, C<lib>,
C<t> or C<xt>.  It returns what that policy needs from the file, as data that
JSON can hold.

C<stash_checks_stamps>, when true, says that the stash of the collector
records the stamp of each file that it was worked out from, as C<stamp_of>
gives it, and that the policy works out again what was worked out from a
stamp that has changed.  Then C<keep> writes that stash to the cache even
while a document from L</use_document> stands in for a file.  The stamp of a
document matches no file on disk, so the next process works that part out
again from the file.  Without it, such a stash stays in the process.

Registering a name again replaces it.  Dies on a missing name or a
C<collect> that is not a code reference.

Returns Str, the name.

=head3 stamp

    my $stamp = Perl::Critic::Distribution->stamp($file);

What changes when a file does: its device, inode, size, and modification and
change times, as one string.  The inode changes when an editor saves by
renaming a new file over the old one, and the times are to the nanosecond, so
an edit that keeps the size within one second still changes it.

Returns Str, or undef if the file cannot be read.

=head3 root_of

    my ( $root, $area ) = Perl::Critic::Distribution->root_of($file);

The root of the distribution that C<$file> belongs to, and which of F<bin/>,
F<lib/>, F<t/> and F<xt/> of it the file is in.

The root is the nearest directory above the file with a F<dist.ini>,
F<Makefile.PL>, F<Build.PL>, F<META.json>, F<META.yml>, F<cpanfile> or F<.git>
in it.  So a file in F<t/lib> is in F<t/>, not in a distribution whose root is
F<t/>.  With no such directory anywhere above, the root is the directory that
holds the nearest F<bin/>, F<lib/>, F<t/> or F<xt/> that the file is in.

A file with no such directory above it is in no distribution if it is under a
directory of installed modules.  These are the directories that Perl installs
to, as L<Config> names them, and each directory of C<PERL5LIB>, where
L<local::lib> installs.  Without this rule, the root of an installed module is
the directory that holds the whole library, and a check of the module parses
every module installed there.  A checkout in C<PERL5LIB> needs a root marker,
such as F<.git>, to keep its root.

A module in F<blib/lib> of a root is in F<lib/> of that root, and a program in
F<blib/script> is in F<bin/>.  ExtUtils::MakeMaker and Module::Build copy
F<lib/> and the programs of the distribution there, and the tests of a build,
such as the author test of Perl::Critic, read those copies.  Nothing else in
F<blib/> is in any part.

Returns a list of two Str, the root and the part, or an empty list when the
file is in none of the parts, or in no distribution.

=head3 default_cache_dir

F<$XDG_CACHE_HOME/perl-critic-distribution>, or
F<~/.cache/perl-critic-distribution> when C<XDG_CACHE_HOME> is not set.

Returns Str, or undef when neither that nor C<HOME> is set.

    my $dir = Perl::Critic::Distribution->default_cache_dir();

=head3 for_file

    my $dist = Perl::Critic::Distribution->for_file( $file, cache_dir => $dir );
    my $dist = Perl::Critic::Distribution->for_file( $file, cache => $on, cache_dir => $dir );

The distribution that C<$file> belongs to, as C<root_of> finds it, or undef
for a file in none.  Source with no file name, such as a string handed to
C<critique>, belongs to none.

C<cache_dir> is where the cache is kept.  Without it, C<default_cache_dir>.
Undef keeps no cache.  The same root and cache directory return the same
object for the life of the process.

C<cache> is for a policy that takes the parameters of C<policy_parameters>,
and passes on what it got.  With C<cache>, a false value keeps no cache, and
an empty C<cache_dir> means C<default_cache_dir>.

Returns a Perl::Critic::Distribution object, or undef for a file in no
distribution.

=head3 use_document

    Perl::Critic::Distribution->use_document( $file, $ppi );
    Perl::Critic::Distribution->use_document( $file, $source );
    Perl::Critic::Distribution->use_document( $file, undef );

Says what C<$file> holds now, in place of what is on disk: a
L<PPI::Document>, or a string of Perl source, which is parsed when a collector
first needs it.  An editor gives the document of its buffer, the one that
Perl::Critic checks, so that the file is parsed once.  The file need not
exist yet.  Undef forgets the document, and the file is read from disk again.
See L</A FILE THAT IS OPEN IN AN EDITOR>.

It holds for every distribution of this process until it is replaced or
forgotten.  Each call makes each distribution compare the stamps of its files
again, at its next C<collected>, C<area_of>, C<stamp_of> or C<stash>.  Only
the files whose stamp changed, and the file of the document, are read again.

Dies when C<$file> is undef, or when C<$content> is a reference to anything
but a PPI::Document.

Returns Str, the absolute path of the file, by which C<collected> keys it.
Returns undef, and keeps nothing, when the directory of C<$file> does not
exist, since no distribution holds such a file.

=head3 document_of

    my $ppi = Perl::Critic::Distribution->document_of($file);

The L<PPI::Document> that C<use_document> holds for C<$file>.  A policy that
checks a document can compare it with this one.  If they are the same object,
the entry of C<$file> in C<collected> comes from that document, so the policy
does not have to walk the document again.

A document that C<use_document> got as a string has a PPI::Document only
after a collector in this process parsed it.

Returns InstanceOf["PPI::Document"], or undef when C<use_document> holds no
document for C<$file>, or holds only its source.

=head3 has_document

    my $held = Perl::Critic::Distribution->has_document($file);

Whether C<use_document> holds a document for C<$file>, as a PPI::Document or
as source.  The stamp of such a file is the stamp of its document, which no
later process matches.  So a policy whose stash records stamps need not write
the cache for a change to the entry of such a file alone.

Returns Bool.

=head3 root

The root directory of the distribution.

Returns Str, the absolute path.

    my $root = $dist->root();

=head3 collected

    my $by_file = $dist->collected($name);

What the collector C<$name> returned for each file of the distribution, keyed
by the absolute path of the file.  A file that PPI cannot
parse is not in it.  Reads the distribution the first time any collector asks,
and again for a collector that registered after that.  Dies on a name that is
not registered.

Returns HashRef, from each file to what the collector returned for it.

=head3 collected_from

    my $found = $dist->collected_from( $name, $doc );

What the collector C<$name> returned for the file of a
L<Perl::Critic::Document>, when the PPI document of C<$doc> is the one that
L</use_document> holds for that file.  Then the entry comes from that
document, and a policy that checks C<$doc> does not have to walk it again.
See L</A FILE THAT IS OPEN IN AN EDITOR>.

Only the entry of that file is looked up, so it costs less than
C<collected>.  Dies on a name that is not registered.

Returns Any, the entry, or undef when C<use_document> holds another document
or none for the file, when C<$doc> has no file, or when the distribution does
not read the file.

=head3 load_cache

    my $loaded = $dist->load_cache();

Reads the cache on disk into this object, and marks nothing as current.  So
the next C<collected> still compares the stamp of each file, and collects each
file that changed, as it does after a read of the cache.

A worker that forks a child for each check calls this in the parent, so that
no child reads the whole cache again.  What a child collects stays in the
child, so a file that changed after the read is collected again by each child.
The parent calls this again, for example after each check, to read what the
children wrote to the cache.

Does nothing on an object that refreshed in this process, because what it
holds is then newer than the cache.

Returns Bool: true when the cache was read, false when this object refreshed
already or no cache could be read.

=head3 runner

    Perl::Critic::Distribution->runner( sub { my ($jobs) = @_; ...; return \@results } );
    my $runner = Perl::Critic::Distribution->runner();

Sets, for this process, the sub that runs the collectors of a refresh, and
returns the sub that is set.  Without an argument, returns the sub only.

The sub gets an array of jobs.  Each job is a sub that takes no arguments and
returns a hash of what each of its collectors returned, by name, or undef
when PPI cannot parse its file.  The sub returns an array of what each job
returned, in the order of the jobs, and dies when a job dies.

The jobs change nothing outside themselves, and what they return is data that
JSON can hold.  So a runner can run them at the same time in child
processes, and send each result back to the parent.  A file that changed in an
editor gets one job for each collector, so its collectors can run at the same
time, on the one parse of the file that each child shares.

The default is L</run_serially>.

Returns CodeRef, the runner.

=head3 run_serially

    my $results = Perl::Critic::Distribution::run_serially( \@jobs );

The default runner: runs each job in turn, in this process.

Returns ArrayRef, what each job returned, in the order of the jobs.

=head3 area_of

    my $area = $dist->area_of($file);

C<bin>, C<lib>, C<t> or C<xt>: which part of the distribution a file it read
is in.

Returns Str, or undef for a file that it did not read.

=head3 stamp_of

The stamp, as C<stamp> makes it, that a file had when the distribution was
read.  A policy that keeps derived data in its C<stash> can compare it, to
tell which files changed.  For a file that was read from a document given to
L</use_document>, it is a stamp of that document, which changes with each
call of C<use_document> and is never the stamp of a file.

Returns Str, or undef for a file that it did not read.

    my $stamp = $dist->stamp_of($file);

=head3 stash

    my $data = $dist->stash($name);

What the policy registered as C<$name> last kept with C<keep>, in this process
or in the cache on disk.  It is for data that a policy works out from what its
collector returned for every file, and that costs time to work out again.
Dies on a name that is not registered.

Returns Any, the data, or undef when there is nothing, or when it was kept by
another version of the collector.

=head3 keep

    $dist->keep( $name, $data );

Keeps C<$data> as the stash of C<$name>, and writes the cache.  While a
document from L</use_document> stands in for a file of the distribution, the
stash is kept in this process only, and the cache is not written, unless the
collector registered with C<stash_checks_stamps>.  The cache never holds what
the collectors found in a document.  Dies on a name that is not registered.

Returns Bool, true if the cache was written, which is never when there is no
cache directory, nor while a document stands in for a file and the collector
does not check stamps.

=head2 FOR POLICIES

What a policy that reads the whole distribution usually needs as well.

=head3 policy_parameters

    sub supported_parameters {
        return ( { name => 'my_own', ... }, Perl::Critic::Distribution->policy_parameters() );
    }

The parameters C<cache> and C<cache_dir>, for C<supported_parameters> of a
policy.  C<cache> is on by default, and an empty C<cache_dir> means
C<default_cache_dir>.  Perl::Critic puts them in C<< $policy->{_cache} >> and
C<< $policy->{_cache_dir} >>, which C<for_file> takes as they are:

    Perl::Critic::Distribution->for_file( $file, cache => $self->{_cache}, cache_dir => $self->{_cache_dir} );

Give every policy that reads the distribution the same C<cache_dir>, or none,
so that they share a parse.

Returns a list of HashRef, one for each parameter.

=head3 called_by_perl

    my @names = Perl::Critic::Distribution->called_by_perl();

The subs that Perl or a framework calls by name, so that no code in the
distribution calls them: the blocks such as C<BEGIN>, C<AUTOLOAD>,
C<DESTROY>, C<import> and C<unimport>, C<CLONE>, the hooks of Moose and Moo
such as C<BUILD>, and the methods of the tie interface.  A policy that judges
a sub by who calls it leaves these alone.

Returns a list of Str, the names.

=head3 walk

    Perl::Critic::Distribution->walk( $ppi, $visit );
    Perl::Critic::Distribution->walk( $node, $visit, package => $package, sub => $sub );

Calls C<< $visit->( $element, $package, $sub ) >> for each element below
C<$node>, in source order.  C<$package> is the package that the element is
in.  C<$sub> is the qualified name of the sub that the element is in, such as
C<Some::Thing::helper>, or undef outside every sub.

A package statement changes the package of the statements after it in the
same block, and a package block changes the package inside its block.  The
visit sees the package statement, and then what is in its block, but not the
name in the statement.  A sub statement is seen with the sub around it, and
what is in it with the sub that it defines.  A forward declaration defines no
sub.

C<package> and C<sub> give the context of C<$node>, for code that is not a
whole file, such as a document parsed from inside a string.  Without them,
C<$node> is in C<main> and in no sub.

=head1 BUGS

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/Troglodyne-Internet-Widgets/perl-critic-distribution/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 AUTHORS

Current Maintainers:

=over 4

=item *

George S. Baugh <george@troglodyne.net>

=back

=head1 CONTRIBUTORS

=for stopwords troglodyne-bot troglodyne-robot

=over 4

=item *

troglodyne-bot <troglodyne-bot@users.noreply.github.com>

=item *

troglodyne-robot <trogbot@troglodyne.net>

=back

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Troglodyne LLC


Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:
The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.
THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

=cut

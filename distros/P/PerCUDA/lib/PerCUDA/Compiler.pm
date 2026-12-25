package PerCUDA::Compiler;
use v5.40;
use Carp        ();
use Digest::MD5 qw(md5 md5_hex);
use File::Path  qw(make_path);
use File::Spec;
use File::Temp ();

# Compiles generated CUDA C++ with NVRTC (through CUDA::DriverAPI) for the
# device's own architecture, and caches the compiled image on disk keyed by
# the source, the compute capability and the options.

sub new ($class, %args) {
    my $context = $args{context} // Carp::croak("context is required");
    my $self    = bless {
        context   => $context,
        cache_dir => _set($args{cache_dir}) // _set($ENV{PERCUDA_CACHE_DIR}) // scalar(default_cache_dir()),

        # no fused multiply-add, so that every operation rounds like the perl
        # engine; C++17 for the order of evaluation of = (Analyzer::_check_sequencing)
        options => [ '--fmad=false', '--std=c++17' ],
    }, $class;
    $self->{device} = join '.', $context->compute_capability;
    return $self;
}

# $XDG_CACHE_HOME/percuda, else ~/.cache/percuda (an empty variable is unset).
# Without a home directory there is no default: a directory shared with other
# users (such as /tmp) would let them plant kernels, so undef means no disk
# cache (kernels are compiled in memory every time).
sub default_cache_dir () {
    my $base = _set($ENV{XDG_CACHE_HOME});
    if (!defined $base) {
        my $home = _home() // return;
        $base = File::Spec->catdir($home, '.cache');
    }
    return File::Spec->catdir($base, 'percuda');
}

# $ENV{HOME}, else the home directory of the user in the password database.
sub _home () {
    local $@;
    return _set($ENV{HOME}) // _set(scalar eval { (getpwuid $<)[7] });
}

# The value, or undef when it is undefined or empty.
sub _set ($value) { return defined $value && length $value ? $value : undef }

# The cache file of a source, or undef when there is no cache directory.
sub cache_path ($self, $source) {
    return unless defined $self->{cache_dir};
    my $key = md5_hex(join "\0", $source, $self->{device}, @{ $self->{options} }, $CUDA::DriverAPI::VERSION // '');
    return File::Spec->catfile($self->{cache_dir}, "$key.bin");
}

# A cache file holds a header, the MD5 of the image and the image: a file that
# was cut short or damaged is told apart before the driver sees it (a damaged
# image that still loads could fault the context, which stays broken for the
# whole process).
my $MAGIC = "PerCUDA kernel cache 1\n";

sub entry ($image) { return $MAGIC . md5($image) . $image }

# The image in the contents of a cache file, or '' when it is not intact.
sub _image ($content) {
    my $head = length($MAGIC) + 16;
    return '' if length($content) <= $head || substr($content, 0, length $MAGIC) ne $MAGIC;
    my $image = substr($content, $head);
    return md5($image) eq substr($content, length $MAGIC, 16) ? $image : '';
}

# Returns ($program, $from_cache). The driver loads images lazily, so an image
# that passes the checksum but is still broken may only show up on the first
# run; callers then use compile(). One the driver refuses at once is compiled
# again here.
sub program ($self, $source) {
    my $path  = $self->cache_path($source);
    my $image = defined $path ? _image(_slurp($path)) : '';
    if (length $image) {
        local $@;    # the caller's $@ stays
        my $program = eval { $self->{context}->load($image) };
        return ($program, 1) if $program;
    }
    return ($self->compile($source), 0);
}

# Contents of a file, or '' when it cannot be read.
sub _slurp ($path) {
    open my $fh, '<:raw', $path or return '';
    my $content = do { local $/; <$fh> };
    close $fh;
    return $content // '';
}

# Compiles with NVRTC and replaces the cache entry.
sub compile ($self, $source) {
    my $program = $self->{context}->compile($source, name => 'percuda.cu', options => $self->{options});
    my $path    = $self->cache_path($source);
    return $program unless defined $path;
    local $@;    # the caller's $@ stays
    eval {
        make_path($self->{cache_dir});
        my $tmp = File::Temp->new(DIR => $self->{cache_dir}, SUFFIX => '.tmp');
        binmode $tmp;
        print {$tmp} entry($program->image);
        close $tmp or die "close: $!";
        rename $tmp->filename, $path or die "rename: $!";
        $tmp->unlink_on_destroy(0);
        1;
    } or Carp::carp("PerCUDA: cannot write the kernel cache $path: $@");
    return $program;
}

1;

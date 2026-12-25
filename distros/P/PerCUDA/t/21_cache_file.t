use v5.40;
use Test2::V0;
use File::Temp ();
use PerCUDA::Compiler;

# The kernel cache file format, without a GPU: a context that only knows what
# the compiler asks of it. A cache file that is cut short, damaged or in an
# older format is never handed to the driver; it is compiled again and the
# entry replaced.

package MockProgram {
    sub new   ($class, $image) { return bless { image => $image }, $class }
    sub image ($self)          { return $self->{image} }
}

package MockContext {
    sub new                ($class) { return bless { compiled => 0, loaded => [] }, $class }
    sub compute_capability ($self)  { return (8, 6) }

    sub compile ($self, $source, %options) {
        $self->{compiled}++;
        return MockProgram->new("IMAGE($source)" . ('.' x 2000));
    }

    sub load ($self, $image) {
        push @{ $self->{loaded} }, $image;
        die "CUDA_ERROR_INVALID_IMAGE\n" if $image =~ /REFUSED/;
        return MockProgram->new($image);
    }
}

my $dir     = File::Temp->newdir;
my $context = MockContext->new;
my $c       = PerCUDA::Compiler->new(context => $context, cache_dir => "$dir");
my $source  = 'kernel source';
my $path    = $c->cache_path($source);

sub slurp ($file) { open my $fh, '<:raw', $file or die "$file: $!"; local $/; return scalar <$fh> }

sub spew ($file, $content) {
    open my $fh, '>:raw', $file or die "$file: $!";
    print {$fh} $content;
    close $fh;
    return;
}

my ($program, $cached) = $c->program($source);
is $cached,              0, 'no entry: compiled';
is $context->{compiled}, 1, 'once';
my $good = slurp($path);
is $good,   PerCUDA::Compiler::entry($program->image), 'the entry is the header, the checksum and the image';
isnt $good, $program->image,                           'which is more than the image';

($program, $cached) = $c->program($source);
is $cached,              1,                               'second time: from the cache';
is $context->{compiled}, 1,                               'without compiling';
is $program->image,      "IMAGE($source)" . ('.' x 2000), 'the image of the entry is what was compiled';

my %broken = (
    'cut to 0 bytes'              => '',
    'cut to 1 byte'               => 'x',
    'cut to the header'           => substr($good, 0, 20),
    'cut to 100 bytes'            => substr($good, 0, 100),
    'cut to 1000 bytes'           => substr($good, 0, 1000),
    'one byte missing'            => substr($good, 0, length($good) - 1),
    'a byte appended'             => $good . 'x',
    'a flipped byte in the image' => do { my $x = $good; substr($x, 2000, 1) = chr(ord(substr($x, 2000, 1)) ^ 1); $x },
    'a flipped byte in the checksum' => do { my $x = $good; substr($x, 30, 1) = chr(ord(substr($x, 30, 1)) ^ 1); $x },
    'an image in the format without header' => "IMAGE($source)" . ('.' x 2000),
    'garbage'                               => 'garbage' x 100,
);

for my $name (sort keys %broken) {
    spew($path, $broken{$name});
    my $compiled = $context->{compiled};
    my @loaded   = @{ $context->{loaded} };
    ($program, $cached) = $c->program($source);
    is $cached,                                                            0,             "$name: compiled again";
    is $context->{compiled},                                               $compiled + 1, "$name: once";
    is [ @{ $context->{loaded} }[ @loaded .. $#{ $context->{loaded} } ] ], [],    "$name: the driver did not see it";
    is slurp($path),                                                       $good, "$name: the entry is replaced";
    ($program, $cached) = $c->program($source);
    is $cached, 1, "$name: and used next time";
}

# An image the driver refuses although the checksum is right
spew($path, PerCUDA::Compiler::entry('REFUSED image'));
my $compiled = $context->{compiled};
($program, $cached) = $c->program($source);
is [ $cached, $context->{compiled} ], [ 0, $compiled + 1 ], 'an image the driver refuses to load is compiled again';
is slurp($path),                      $good,                'and replaced';

done_testing;

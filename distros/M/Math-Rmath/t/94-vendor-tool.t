use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use File::Spec::Win32 ();
use File::Spec::Unix ();
use Archive::Tar;
use Digest::SHA;

my $tmp = tempdir(CLEANUP=>1);
my $archive = File::Spec->catfile($tmp,'R-4.6.2.tar.gz');
my $tar = Archive::Tar->new;
my @required = qw(VERSION SVN-REVISION src/include/Rmath.h0.in
    src/include/R_ext/Boolean.h src/include/R_ext/Print.h
    src/include/R_ext/Random.h src/include/R_ext/RS.h
    src/main/RNG.c src/library/base/R/TAOCP.R src/library/parallel/src/rngstream.c
    src/nmath/standalone/Makefile.in src/nmath/standalone/test.c src/nmath/standalone/sunif.c);
for my $path (@required) {
    $tar->add_data("R-4.6.2/$path",$path eq 'VERSION' ? "4.6.2\n" : "fixture\n");
}
$tar->add_data('R-4.6.2/UNSELECTED','not a binding dependency');
my @unused=qw(Altrep.h Applic.h Arith.h BLAS.h Callbacks.h Complex.h
    Connections.h Constants.h Error.h eventloop.h GetX11Image.h
    GraphicsDevice.h GraphicsEngine.h Itermacros.h Lapack.h libextern.h
    Linpack.h MathThreads.h Memory.h ObjectTable.h Parse.h QuartzDevice.h
    Rallocators.h Rdynload.h Riconv.h RStartup.h stats_package.h stats_stubs.h
    Utils.h Visibility.h);
for my $header (@unused) {
    $tar->add_data("R-4.6.2/src/include/R_ext/$header",'unused upstream header');
}
$tar->write($archive,1) or die 'write archive';
sub sha ($path) {
    open my $fh,'<:raw',$path or die $!;
    return Digest::SHA->new(256)->addfile($fh)->hexdigest;
}
sub run (@args) {
    open my $pipe,'-|',$^X,'maint/vendor-r.pl',@args or die $!;
    my $output = do { local $/; <$pipe> };
    close $pipe;
    return ($?,$output);
}
my @base = ('--archive',$archive,'--sha256',sha($archive),'--version','4.6.2');
my $tree = File::Spec->catdir($tmp,'staged');
my ($status,$output) = run(@base,'--output',$tree);
is($status,0,'stage selected files into a new tree');
like($output,qr/active vendor tree unchanged/,'staging does not replace active vendor tree');
ok(!-e File::Spec->catfile($tree,'UNSELECTED'),'unselected sources not copied');
($status,$output) = run(@base,'--check',$tree);
is($status,0,'byte-for-byte staged-tree verification');
like($output,qr/Verified 13 unmodified files/,'selection count');
for my $header (@unused) {
    ok(!-e File::Spec->catfile($tree,'src','include','R_ext',$header),
        "vendoring excludes unused header $header");
}
for my $name (qw(test.c sunif.c)) {
    ok(-f File::Spec->catfile($tree,'src','nmath','standalone',$name),
        "standalone $name is retained by vendoring");
}
for my $header (qw(Boolean.h Print.h Random.h RS.h)) {
    my $incomplete=Archive::Tar->new;
    for my $path (@required) {
        next if $path eq "src/include/R_ext/$header";
        $incomplete->add_data("R-4.6.2/$path",$path eq 'VERSION' ? "4.6.2\n" : "fixture\n");
    }
    my $missing=File::Spec->catfile($tmp,"missing-$header.tar.gz");
    $incomplete->write($missing,1) or die 'write missing-header fixture';
    my $destination=File::Spec->catdir($tmp,"missing-$header");
    my ($failed)=run('--archive',$missing,'--sha256',sha($missing),
        '--version','4.6.2','--output',$destination);
    ok($failed,"missing required $header rejected");
    ok(!-e $destination,'missing-header rejection precedes output creation');
}
($status) = run(@base,'--output',$tree);
ok($status,'refuse to overwrite an existing output tree');
($status) = run('--archive',$archive,'--sha256',('0'x64),'--version','4.6.2','--check',$tree);
ok($status,'incorrect checksum rejected before archive traversal');
($status) = run('--archive',$archive,'--sha256',sha($archive),'--version','4.6.3','--check',$tree);
ok($status,'archive release identity mismatch rejected');
open my $fh,'>>',File::Spec->catfile($tree,'VERSION') or die $!;
print {$fh} 'modified'; close $fh;
($status) = run(@base,'--check',$tree);
ok($status,'modified vendored bytes rejected');
$tar->add_data('R-4.6.2/src/nmath/unsafe.c','',{type=>'2',linkname=>'/outside'});
$tar->write($archive,1) or die 'write malicious fixture';
($status) = run('--archive',$archive,'--sha256',sha($archive),'--version','4.6.2',
    '--output',File::Spec->catdir($tmp,'unsafe'));
ok($status,'selected symlink rejected without extraction');
ok(!-e File::Spec->catdir($tmp,'unsafe'),'invalid archive left no output tree');
my $unsafe_number=0;
for my $path ('src/nmath/..\\..\\escape.c','src/nmath/C:escape.c',
              'src/include/R_ext/..\\escape.h') {
    my $hostile = Archive::Tar->new;
    for my $required (@required) {
        $hostile->add_data("R-4.6.2/$required",$required eq 'VERSION' ? "4.6.2\n" : "fixture\n");
    }
    # add_data normally splits paths using the host File::Spec. On Windows,
    # that can normalize away the very backslashes/.. this fixture must test.
    # Set the short raw tar name *after* adding a harmless placeholder.
    # write() also splits names, independently of add_data().
    my $raw="R-4.6.2/$path";
    my $entry=$hostile->add_data('placeholder',"unsafe\n");
    $entry->prefix('');
    $entry->name($raw);
    my $normalizations=0;
    {
        # Model the writer's Win32 path splitting on every host. This is only
        # fixture construction: the real vendoring child remains unmodified.
        no warnings 'redefine';
        local *Archive::Tar::File::_prefix_and_file = sub ($entry,$name) {
            ++$normalizations;
            my ($volume,$dirs,$file)=File::Spec::Win32->splitpath($name,$entry->is_dir);
            my @dirs=File::Spec::Win32->splitdir(File::Spec::Win32->canonpath($dirs));
            return (File::Spec::Unix->catdir(@dirs),$file);
        };
        # Documented Archive::Tar switch: write the complete short name as-is,
        # rather than splitting it again through the host File::Spec.
        local $Archive::Tar::DO_NOT_USE_PREFIX=1;
        $hostile->write($archive,1) or die 'write hostile path fixture';
    }
    is($normalizations,0,'hostile fixture serialization never normalizes member names');
    my $roundtrip=Archive::Tar->new($archive,1) or die 'read hostile fixture';
    my @members=$roundtrip->get_files;
    is($members[-1]->full_path,$raw,'unsafe path survives tar roundtrip verbatim');
    my $destination = File::Spec->catdir($tmp,'portable-unsafe-'.++$unsafe_number);
    ($status) = run('--archive',$archive,'--sha256',sha($archive),'--version','4.6.2',
        '--output',$destination);
    ok($status,"reject unsafe portable selected path: $path");
    ok(!-e $destination,'rejection precedes output tree creation');
}
done_testing;

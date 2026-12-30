package Perl::Standalone::Native::Windows;
use v5.24;
use warnings;
use experimental qw(lexical_subs signatures);

use DynaLoader ();
use File::Spec ();
use File::Temp ();
require Win32 if $^O eq 'MSWin32';

# Windows locks mapped DLLs. Keep one reference per interpreter until
# teardown, including for XSUBs inherited by a cloned interpreter.
my @mappings;

sub load ($bytes, $write_image) {
    my $dir = File::Temp->newdir('psn-XXXXXXXX', TMPDIR => 1);
    my $fh = File::Temp->new(DIR => "$dir", SUFFIX => '.dll');
    $write_image->($fh, $bytes);
    my $path = File::Spec->rel2abs($fh->filename);
    close $fh or die "Close $path: $!";
    my $lib = DynaLoader::dl_load_file($path, 0)
        or die "Load native DLL: " . DynaLoader::dl_error();
    $fh->unlink_on_destroy(0);
    $dir->unlink_on_destroy(0);
    push @mappings, bless { lib => $lib, path => $path, dir => File::Spec->rel2abs("$dir") }, __PACKAGE__;
    return { lib => $lib, path => $path };
}

sub CLONE {
    # DynaLoader's own CLONE may not have initialized its context yet.
    # A failed clone must never free a reference owned by its parent.
    my @original = map { delete $_->{lib} } @mappings;
    for my $mapping (@mappings) {
        my $lib = Win32::LoadLibrary($mapping->{path});
        $mapping->{lib} = $lib;
        die "Cannot retain native DLL" unless $lib && $lib == shift @original;
    }
}

sub DESTROY ($self) {
    return unless $self->{lib};
    Win32::FreeLibrary($self->{lib});
    # Only the last interpreter can remove the mapped file.
    rmdir $self->{dir} if unlink $self->{path};
}

1;

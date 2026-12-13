package builder::MyBuilder;
use v5.26;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);
use parent 'Module::Build';

use File::Find ();

# Perlier::Tree (XS) links the vendored tree-sitter runtime and the
# tree-sitter-perl grammar statically: installing needs a C compiler only
# (gcc or clang: Linux and macOS are the targets).
sub new($class, %args) {
  # The phrase CPAN testers report as NA (not supported) instead of FAIL
  die "OS unsupported\n" if $^O eq 'MSWin32';
  return $class->SUPER::new(
    %args,
    c_source => ['csrc'],
    include_dirs => ['vendor/tree-sitter/include', 'vendor/tree-sitter/src'],
    extra_compiler_flags => ['-std=gnu11'], # tree-sitter is C11
  );
}

# csrc/*.c only #include vendor/: Module::Build sees no change there
sub ACTION_code($self) {
  my @vendor;
  File::Find::find(sub { push @vendor, $File::Find::name if -f }, 'vendor');
  my @objects = glob 'csrc/*.o';
  unlink @objects if @objects && !$self->up_to_date(\@vendor, \@objects);
  # XSLoader refuses an object compiled for another version than the
  # module's, and a release changes it without rerunning Build.PL: forget
  # the version Build.PL read
  delete $self->{properties}{dist_version};
  my $version = $self->dist_version;
  if (($self->notes('xs_version') // '') ne $version) {
    unlink glob 'lib/Perlier/Tree.{c,o}';
    $self->notes(xs_version => $version);
  }
  return $self->SUPER::ACTION_code;
}

1;

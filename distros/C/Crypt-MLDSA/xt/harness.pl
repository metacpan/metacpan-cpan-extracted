use v5.24;
use warnings;
use experimental 'signatures';
use Config;
use File::Temp qw(tempdir);
use ExtUtils::CBuilder;

sub harness ($name, %args) {
    state $dir = tempdir(CLEANUP => 1);
    my $builder = ExtUtils::CBuilder->new(quiet => 1);
    my $obj = $builder->compile(
        source       => "xt/$name.c",
        object_file  => "$dir/$name$Config{obj_ext}",
        include_dirs => ['vendor/mldsa-native/mldsa'],
        defines      => $args{native} ? { PM_NATIVE => 1 } : {},
    );
    my @objects = ($obj);
    push @objects, "src/backend$Config{obj_ext}" if $args{native};
    return scalar $builder->link_executable(
        objects            => \@objects,
        extra_linker_flags => $args{ldflags},
    );
}

1;

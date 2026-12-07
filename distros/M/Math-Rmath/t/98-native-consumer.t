use v5.36;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use Cwd qw(abs_path);
use Config;
use Scalar::Util qw(weaken);
use ExtUtils::ParseXS;
use ExtUtils::CBuilder;
use DynaLoader;
use Math::Rmath;

# Build a separate XS consumer using ONLY the installed public header. This
# catches interface/ownership regressions that descriptor hash checks cannot.
my $dir = tempdir(CLEANUP=>1);
my $xs = File::Spec->catfile($dir,'NativeConsumer.xs');
my $c = File::Spec->catfile($dir,'NativeConsumer.c');
open my $fh,'>',$xs or die "$xs: $!";
print {$fh} <<'XS';
#include "EXTERN.h"
#include "perl.h"
#include "XSUB.h"
#include "Native.h"

static MathVectorNativeV1 held;
static int holding = 0;

MODULE = MathRmathNativeConsumer PACKAGE = MathRmathNativeConsumer
PROTOTYPES: DISABLE

void
hold(vector)
    SV *vector
  CODE:
    MathVectorNativeV1 next = mathvector_borrow_v1(aTHX_ vector);
    if (holding) mathvector_release_v1(aTHX_ &held);
    held = next;
    holding = 1;

SV *
values()
  CODE:
    if (!holding) croak("No borrowed vector");
    AV *av = newAV();
    for (size_t i = 0; i < held.length; i++)
        av_push(av, mathvector_is_valid_v1(&held,i) ?
            newSVnv(held.data[i]) : newSV(0));
    RETVAL = newRV_noinc((SV *)av);
  OUTPUT: RETVAL

UV
address()
  CODE:
    if (!holding) croak("No borrowed vector");
    RETVAL = PTR2UV(held.data);
  OUTPUT: RETVAL

void
drop()
  CODE:
    if (holding) mathvector_release_v1(aTHX_ &held);
    holding = 0;
XS
close $fh or die "$xs: $!";
ExtUtils::ParseXS->process_file(filename=>$xs,output=>$c);
my $builder = ExtUtils::CBuilder->new(quiet=>1);
my $object = $builder->compile(source=>$c,include_dirs=>[abs_path(Math::Rmath::include_dir())]);
my $explicit = $builder->compile(source=>$c,
    object_file=>File::Spec->catfile($dir,'ExplicitContext'.$Config{obj_ext}),
    include_dirs=>[abs_path(Math::Rmath::include_dir())],
    extra_compiler_flags=>['-DPERL_NO_GET_CONTEXT']);
ok(-s $explicit,'public header compiles for explicit-context XS consumers');
my $library = $builder->link(objects=>$object,module_name=>'MathRmathNativeConsumer');
my $handle = DynaLoader::dl_load_file($library,0)
    or die 'Cannot load native consumer: '.DynaLoader::dl_error();
my $symbol = DynaLoader::dl_find_symbol($handle,'boot_MathRmathNativeConsumer')
    or die 'Cannot find native consumer bootstrap: '.DynaLoader::dl_error();
my $boot = DynaLoader::dl_install_xsub('MathRmathNativeConsumer::bootstrap',$symbol,$library);
$boot->();

my $parent = mv((0..8),NA,10,NaN,12);
my $view = $parent->slice('9:12');
my $address = $view->as_native->{data_ptr};
my $weak = $view;
weaken($weak);
MathRmathNativeConsumer::hold($view);
is(MathRmathNativeConsumer::address(),$address,'separate XS consumer borrows exact payload pointer');
my $values = mv(MathRmathNativeConsumer::values());
is_deeply($values->is_na->to_arrayref,[1,0,1,0],'consumer honors non-byte-aligned validity mask');
is_deeply($values->is_nan->to_arrayref,[0,0,1,0],'consumer distinguishes valid NaN from NA');
is($values->at(1),10,'consumer reads actual values');
$parent->set(indices=>10,values=>99);
is(MathRmathNativeConsumer::values()->[1],99,'borrowed descriptor is not a payload snapshot');
undef $view;
undef $parent;
ok(defined $weak,'borrowed descriptor anchors vector after caller references disappear');
is(MathRmathNativeConsumer::values()->[1],99,'buffer survives through borrowed owner');
MathRmathNativeConsumer::drop();
ok(!defined $weak,'releasing descriptor releases last vector owner');
MathRmathNativeConsumer::drop();
pass('consumer can safely guard repeated release');
MathRmathNativeConsumer::hold(mv());
is_deeply(MathRmathNativeConsumer::values(),[],'empty native borrow is valid');
MathRmathNativeConsumer::drop();
DynaLoader::dl_unload_file($handle) if DynaLoader->can('dl_unload_file');
done_testing;

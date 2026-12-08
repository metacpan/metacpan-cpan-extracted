#! /usr/bin/env perl
use FindBin;
use lib "$FindBin::RealBin/lib";
use Test2WithExplain;
use CodeGen::Cpppp;

my $cpppp= CodeGen::Cpppp->new;
my $class= $cpppp->compile_cpppp(\<<'C', __FILE__, __LINE__+1);
## section PUBLIC;
struct Example;
extern int example(struct Example *);
## section PROTECTED;
struct Example {
   int a;
};
## section PRIVATE;
int example(struct Example *e) {
   (void)e;
}
C

my $tpl= $class->new;
is( $tpl->output, object {
   call [ get => 'public' ], "struct Example;\nextern int example(struct Example *);\n";
   call [ get => 'protected' ], "struct Example {\n   int a;\n};\n";
   call [ get => 'private' ], "int example(struct Example *e) {\n   (void)e;\n}\n";
});

is( '' . $tpl->output, 
   "struct Example;\nextern int example(struct Example *);\n"
   ."struct Example {\n   int a;\n};\n"
   ."int example(struct Example *e) {\n   (void)e;\n}\n"
);

subtest private_decl => sub {
   my $out= CodeGen::Cpppp::Output->new;
   is( [ $out->section_list ], [qw( public protected private_decl private )], 'default sections' );
   $out->declare_sections('extra');
   is( [ $out->section_list ], [qw( public protected extra private_decl private )],
      'new sections go before private_decl' );
   $out->append(private => "int x= X;\n");
   $out->append(private_decl => "#define X 1\n");
   is( $out->get, "#define X 1\nint x= X;\n", 'private_decl is written before private' );

   my $class= $cpppp->compile_cpppp(\<<'C', __FILE__, __LINE__+1);
int x= X;
## section PRIVATE_DECL;
#define X 1
C
   is( $class->new->output->get, "#define X 1\nint x= X;\n", 'PRIVATE_DECL constant in a template' );
};

subtest section_meta => sub {
   my $out= CodeGen::Cpppp::Output->new;
   is( $out->section_meta('private_decl'), {}, 'starts empty' );
   $out->section_meta('private_decl')->{example}= 1;
   is( $out->section_meta('private_decl'), { example => 1 }, 'persists' );
   is( $out->section_meta('private'), {}, 'separate for each section' );
   like( dies { $out->section_meta('nonexistent') }, qr/Unknown section/, 'section must be declared' );
};

done_testing;

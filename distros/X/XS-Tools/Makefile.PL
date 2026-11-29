use ExtUtils::MakeMaker;

WriteMakefile(
    NAME         => 'XS::Tools',
    VERSION_FROM => 'lib/XS/Tools.pm',
	XS           => {'Tools.xs' => 'Tools.c' },
    LIBS         => ['-L/usr/local/lib'],    # 需要额外库可加 -lsyslog 等
    INC          => '-I.',   # 包含 Tools.h 的路径
	OBJECT       => '$(O_FILES)',
	test 			=> {"TESTS" => "t/*.t"},
	clean        	=> { FILES => ['Tools.c',"Makefile.old","MANIFEST.bak","MANIFEST"] },
);

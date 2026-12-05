#!perl

on configure => sub {
    requires 'ExtUtils::MakeMaker::CPANfile' => 0;
    requires 'Path::Tiny'                    => 0;
};

on runtime => sub {
    requires 'perl'                     => 'v5.28.0';
    requires 'OptArgs2'                 => '2.0.0';
    requires 'Path::Tiny'               => 0;
    requires 'Text::Diff'               => 0;
    requires 'Text::vCard::Addressbook' => 0;
    recommends 'Number::Phone' => 3.9002;
};

on develop => sub {
    requires 'App::githook::perltidy' => 0;
    requires 'Devel::Cover'           => 0;
    requires 'Number::Phone'          => 3.9002;
};

on test => sub {
    test_requires 'Sys::Cmd'  => 'v0.986.1';
    test_requires 'Test2::V0' => 0;
};

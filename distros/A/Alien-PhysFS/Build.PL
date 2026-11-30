use v5.40;
use Alien::Xrepo::MB;

Alien::Xrepo::MB->new(
    module_name        => 'Alien::PhysFS',
    dist_name          => 'Alien-PhysFS',
    dist_abstract      => 'Provide a shared PhysicsFS library via xrepo',
    license            => 'artistic_2',
    requires           => {
        'perl'                  => 'v5.40.0',
        'Alien::Xrepo::Runtime' => 'v1.0.10',
        'File::ShareDir'        => '1.00',
    },
    configure_requires => {
        'Alien::Xrepo::MB' => 'v1.0.10',
        'Module::Build'    => '0',
    },
    build_requires     => { 'Affix' => 'v1.4.3' },
    test_requires      => { 'File::Temp' => '0', 'Test2::V0' => '0' },
)->create_build_script;

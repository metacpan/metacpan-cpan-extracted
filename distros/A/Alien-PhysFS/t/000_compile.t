use v5.40;
use Test2::V0;
use blib;
use Game::PhysicsFS qw[:all];
#
diag 'Game::PhysicsFS::VERSION: ' . $Game::PhysicsFS::VERSION;
diag 'Lib version: ' . Game::PhysicsFS::VERSION();
imported_ok qw[
    init deinit isInit
    mount unmount openRead close
    readBytes writeBytes getLastErrorCode
    ERR_OK ERR_NOT_FOUND ReadFile GetStat
    EnumerateFiles getLinkedVersion VERSION
];
#
done_testing;

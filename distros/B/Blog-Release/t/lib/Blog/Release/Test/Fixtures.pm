package Blog::Release::Test::Fixtures;
use warnings;
use strict;
use Exporter qw(import);
use Blog::Release::Config;
use Blog::Release::Database;
use Blog::Release::Scheduler;
use Blog::Release::Post;

our @EXPORT = qw(
    new_config
    new_database
    new_scheduler
    new_post
);

sub new_config {
    return Blog::Release::Config->new(@_);
}

sub new_database {
    return Blog::Release::Database->new(@_);
}

sub new_scheduler {
    return Blog::Release::Scheduler->new(@_);
}

sub new_post {
    return Blog::Release::Post->new(@_);
}

1;

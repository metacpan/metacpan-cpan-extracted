# NAME

Module::Build::Pluggable - Module::Build meets plugins

# SYNOPSIS

    use Module::Build::Pluggable (
        'Repository',
        'ReadmeMarkdownFromPod',
        'PPPort',
    );

    my $builder = Module::Build::Pluggable->new(
        ... # normal M::B args
    );
    $builder->create_build_script();

# DESCRIPTION

Module::Build::Pluggable adds pluggability for Module::Build.

# PLUGIN NAMES

A plugin name without a prefix is expanded to `Module::Build::Pluggable::$name`,
and the plugin is added to `configure_requires` and `build_requires` of your
distribution, so that users can install it before running `Build.PL`.

If you prefix the name with `+`, it is used as a full package name, and it is
**not** added to `configure_requires` and `build_requires`. Use this for a
plugin that is bundled with your distribution (e.g. in `inc/`):

    use lib 'inc';
    use Module::Build::Pluggable (
        'Repository',          # Module::Build::Pluggable::Repository
        '+My::Build::Plugin',  # inc/My/Build/Plugin.pm, not added to requires
    );

# HOW CAN I WRITE MY OWN PLUGIN?

Module::Build::Pluggable call **HOOK\_prepare** on preparing arguments for `Module::Build->new`, **HOOK\_configure** on configuration step, and **HOOK\_build** on build step.

That's all.

And if you want a help, you can use [Module::Build::Pluggable::Base](https://metacpan.org/pod/Module%3A%3ABuild%3A%3APluggable%3A%3ABase) as base class.

# AUTHOR

Tokuhiro Matsuno &lt;tokuhirom AAJKLFJEF@ GMAIL COM>

# SEE ALSO

This module built on [Module::Build](https://metacpan.org/pod/Module%3A%3ABuild).

# LICENSE

Copyright (C) Tokuhiro Matsuno

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

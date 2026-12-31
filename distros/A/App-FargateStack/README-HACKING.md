# README-HACKING

# Table of Contents

* [Before You Dive In...](#before-you-dive-in)
* [Building in a Container](#building-in-a-container)
  * [1. Get the source](#1-get-the-source)
  * [2. Start the container](#2-start-the-container)
  * [3. Build the project](#3-build-the-project)
  * [4. Set up your environment](#4-set-up-your-environment)
  * [5. Try it](#5-try-it)
  * [6. Check your permissions and VPC setup](#6-check-your-permissions-and-vpc-setup)
  * [7. Start hacking](#7-start-hacking)
  * [AWS Credentials](#aws-credentials)
  * [If Your DNS Is in Another Account](#if-your-dns-is-in-another-account)
* [Building on Your Own System](#building-on-your-own-system)
* [Contributing](#contributing)
* [Project Structure](#project-structure)
  * [`bin`](#bin)
  * [`docker`](#docker)
  * [`examples`](#examples)
  * [`lib/App`](#libapp)
  * [`lib/App/FargateStack`](#libappfargatestack)
  * [`lib/App/FargateStack/Builder`](#libappfargatestackbuilder)
  * [`t`](#t)
  * [`smoke-tests`](#smoke-tests)

This README will explain what you need to build `App::FargateStack`
from source...and possibly contribute to the project?

# Before You Dive In...

First, thanks for taking a peek at `App::FargateStack`. It was a lot
of fun learning so much about Fargate to build this project.  I love
me some Fargate! If you need a reminder why, check out the tutorials
on the official [`App::FargateStack` website](https://app-fargatestack.tbcdevelopmentgroup.com).

There are two ways to build the project:

* [In a container](#building-in-a-container) - recommended. You need
  `git` and Docker. Everything else is in the image.
* [On your own system](#building-on-your-own-system) - you need Perl, a
  compiler and a few libraries.

[Back to Table of Contents](#table-of-contents)

# Building in a Container

## 1. Get the source

If you plan to contribute, fork the project on GitHub and clone your
fork instead.

```sh
git clone https://github.com/rlauer6/App-FargateStack.git
cd App-FargateStack
```

If you use an existing clone that you built on your own system, remove
`local/` first. It contains compiled modules that may not work in the
container.

## 2. Start the container

The `rlauer/app-fargatestack-dev` image has Perl and the build tools.
Start it from the `App-FargateStack` directory that you just cloned. The
contents of that directory are at `/work` in the container, for example
`/work/lib` and `/work/bin`. You can edit files with your usual editor
and commit them from outside of the container.

To run what you build against AWS, the container needs your credentials
when it starts, so [export them](#aws-credentials) first. You do not need
them to build the project and run the unit tests.

```sh
docker/dev/run
```

This starts a shell in the container. The script is a `docker run` command
that mounts the directory and passes the AWS variables that you exported.
To run one command instead of a shell, add it to the end, for example
`docker/dev/run make`.

The files you create in the container belong to you.

## 3. Build the project

```sh
make
```

This generates the modules, runs the unit tests and creates the
distribution tarball. It takes 2-3 minutes the first time, because it
installs the modules that the project requires in `local/`. After that it
only does what is needed.

## 4. Set up your environment

You need these settings each time you start a container or open a new
shell.

```sh
export PATH="$PWD/bin:$PATH"
export PERL5LIB="$PWD/lib:$PWD/local/lib/perl5"
```

## 5. Try it

```sh
app-fargatestack version
app-fargatestack help
```

## 6. Check your permissions and VPC setup

This uses AWS, so you need to have started the container with your
credentials.

```sh
app-fargatestack check-permissions
app-fargatestack check-vpcs
```

## 7. Start hacking

Explore the [project structure](#project-structure). The project uses
[CLI::Simple](https://metacpan.org/pod/CLI::Simple) to implement the CLI.
Most commands are `cmd_` methods in `lib/App/FargateStack.pm.in`, and the
code that builds AWS resources is organized as
[Role::Tiny](https://metacpan.org/pod/Role::Tiny) roles.

Calls to AWS go through [Amazon::API](https://metacpan.org/pod/Amazon::API)
and the service classes generated from it, such as `Amazon::API::ECS`. The
service classes are not on CPAN. `make` gets them from the mirror in
`build-mirrors`, where you can also
[verify their signatures](https://cpan.openbedrock.net/signature/index.html).

To change something, edit the `.in` version of the file and run `make`.
This generates the modules in `lib`, runs the unit tests and creates a new
tarball. The files without `.in` are generated, so do not edit them. Run
`make` again after you switch branches or pull.

By default, `make` checks the code with `perltidy` and `perlcritic` and
runs the unit tests before it creates the distribution tarball. For faster
builds while you work:

```sh
export LINT=off
export SKIP_TESTS=1
```

Before you commit, run the full build:

```sh
make clean && make LINT='' SKIP_TESTS=''
```

Run `make help` to see the other targets.

Before you run `app-fargatestack` to test your change, make sure that
`PATH` and `PERL5LIB` point to [your build](#4-set-up-your-environment).

[Back to Table of Contents](#table-of-contents)

## AWS Credentials

You need credentials for any command that uses AWS, such as
`check-permissions`, `check-vpcs`, `plan`, or `apply`. The container
does not have access to your credentials on the host, so you must pass them
to it. Use an account where it is safe to create and delete resources.

Export your credentials and the region in your shell before you
[start the container](#2-start-the-container). If you have version 2 of
the AWS CLI:

```sh
eval "$(aws configure export-credentials --profile my-profile --format env)"
export AWS_DEFAULT_REGION=us-east-1
```

Or, if you have version 2.1.0 or later of
[Amazon::Credentials](https://metacpan.org/pod/Amazon::Credentials), which
does not need the AWS CLI:

```sh
eval "$(amazon-credentials --profile my-profile --region)"
```

Otherwise export `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and
`AWS_SESSION_TOKEN` yourself.

When the credentials expire, leave the container, export new ones and
start it again. What you built is still there.

Do not mount `~/.aws`. Everything that runs in the container could read
all of your profiles. To run the smoke tests, use a
[build on your own system](#building-on-your-own-system) instead.

## If Your DNS Is in Another Account

You only need this for HTTP and HTTPS services, if your hosted zone is not
in the account that you use for testing.

First, [create a role and a profile for
DNS](README.md#create-a-role-for-dns). The examples below use a profile
named `dns`.

On your own system, name the profile:

```sh
app-fargatestack plan --dns-profile dns
```

For the container, export the credentials with names that start with
`AWS_ROUTE53_`, in addition to those for your test account. With the AWS
CLI:

```sh
eval "$(aws configure export-credentials --profile dns --format env |
  sed 's/AWS_/AWS_ROUTE53_/')"
```

Or with `amazon-credentials`:

```sh
eval "$(amazon-credentials --profile dns --prefix AWS_ROUTE53_)"
```

Then [start the container](#2-start-the-container). The title of the
`check-permissions` report shows `Route53 profile: [AWS_ROUTE53_*]` if they
are used. They are valid for one hour, unless you change the role.

[Back to Table of Contents](#table-of-contents)

# Building on Your Own System

You need `perl` 5.16 or later and GNU Make 4.3 or later, as well as
`git`, `curl` and `unzip`. You only need `docker` to work with images.

Some modules are compiled when they are installed. On a Debian based
distribution, install these first (names may differ on others):

```sh
sudo apt-get install build-essential automake cpanminus git curl unzip \
  libperl-dev libssl-dev libexpat1-dev libxml2-dev libzip-dev zlib1g-dev
```

Then install CMB and the development tools:

```sh
cpanm CPAN::Maker::Bootstrapper App::cpm Markdown::Render Pod::Markdown Perl::Tidy Perl::Critic
```

* [CPAN::Maker::Bootstrapper](https://metacpan.org/pod/CPAN::Maker::Bootstrapper) - project build
* [App::cpm](https://metacpan.org/pod/App::cpm) - local dependency installation
* [Markdown::Render](https://metacpan.org/pod/Markdown::Render) and
  [Pod::Markdown](https://metacpan.org/pod/Pod::Markdown) - documentation
* [Perl::Tidy](https://metacpan.org/pod/Perl::Tidy) and
  [Perl::Critic](https://metacpan.org/pod/Perl::Critic) - formatting and linting

[Get the source](#1-get-the-source), then build it:

```sh
make
```

If the build stops because CMB "has drifted", your CMB is not the version
that the project was last built with. That is fine, tell it to continue:

```sh
export CMB_VERSION_DRIFT=ignore
```

The modules that `App::FargateStack` requires are listed in `requires`.
The build installs them in `local/`, not in your Perl installation. The
AWS CLI is not required.

Then continue with [setting up your environment](#4-set-up-your-environment).
You can use your own AWS profiles, so you do not need to export credentials.
If you need another one for DNS, see
[If Your DNS Is in Another Account](#if-your-dns-is-in-another-account).

[Back to Table of Contents](#table-of-contents)

# Contributing

1. Create a branch in your fork.
1. Make your change in the `.in` files. Commands and options are
   documented in `lib/App/FargateStack/Pod.pm.in`.
1. Add a test in `t/` that fails without your change.
1. Before you commit, run `make tidy-changed` to format the modules you
   changed. It uses the project's `.perltidyrc`.
1. Run the [full build](#7-start-hacking). It also runs the unit tests.
1. Check `git status`. Do not commit changes to `Makefile` or the files in
   `.includes/`. They belong to CMB. You do not need to update the
   `ChangeLog`.
1. Open a pull request that describes the problem and how you tested the
   change. Say whether you ran it on AWS.

For a larger change, [open an
issue](https://github.com/rlauer6/App-FargateStack/issues) first so we
can talk about it.

[Back to Table of Contents](#table-of-contents)

# Project Structure

The project is basically laid out to facilitate building a CPAN
distribution.  The sections below explain the purpose of the modules
in each of the subdirectories.

```
.
|-- bin
|-- docker
|-- examples
|-- lib
|   `-- App
|       `-- FargateStack
|           `-- Builder
|-- smoke-tests
`-- t
```

## `bin`

```
app-fargatestack
app-fargatestack-checker-docker
app-fargatestack-docker
```

The files in the `bin` directory are the scripts that invoke the Perl
modules (as
[modulinos](https://perlmaven.com/modulino-both-script-and-module)).

For the most part you should never have to muck with these.

## `docker`

The `docker` directory contains the Makefile and separate build
contexts for the two smoke-test images, the development environment
and the distributable CLI image. `docker/dev/run` starts the development
container. See
[docker/README.md](docker/README.md).

## `examples`

Sample configurations for each type of stack. See
[examples/README.md](examples/README.md).

## `lib/App`

The `lib/App` directory contains Perl modules that interface
with the AWS API and the module that is essentially the
`app-fargatestack` script.

* These modules use native Amazon::API service classes via App::AWS::Native.
  ```
  lib/App/ACM.pm.in
  lib/App/ApplicationAutoscaling.pm.in
  lib/App/CloudTrail.pm.in
  lib/App/EC2.pm.in
  lib/App/EC2/VPC.pm.in
  lib/App/ECR.pm.in
  lib/App/ECS.pm.in
  lib/App/EFS.pm.in
  lib/App/ElbV2.pm.in
  lib/App/Events.pm.in
  lib/App/IAM.pm.in
  lib/App/Logs.pm.in
  lib/App/Route53.pm.in
  lib/App/SecretsManager.pm.in
  lib/App/SQS.pm.in
  lib/App/STS.pm.in
  lib/App/WafV2.pm.in
  ```
* The S3 adapter uses Amazon::S3::Lite.
  ```
  lib/App/S3Api.pm.in
  ```
* The main driver script is implemented in this module:
  ```
  lib/App/FargateStack.pm.in
  ```
* These modules provide shared request state, logging, credential context,
  and native API calls.
  ```
  lib/App/Command.pm.in
  lib/App/AWS.pm.in
  lib/App/AWS/Native.pm.in
  ```
* This module provides a wrapper for `Benchmark` for timing AWS API
  calls.
  ```
  lib/App/BenchmarkRole.pm.in
  ```

## `lib/App/FargateStack`

* This module executes the sequence of steps to create or destroy
   resources.
   ```
   lib/App/FargateStack/Builder.pm.in
   ```
* These modules implement some of the commands. Methods named
  `cmd_{something}` are called directly from the driver script in
  response to command execution.
  ```
  lib/App/FargateStack/Autoscaling.pm.in
  lib/App/FargateStack/CloudTrail.pm.in
  lib/App/FargateStack/CreateStack.pm.in
  lib/App/FargateStack/Image.pm.in
  lib/App/FargateStack/Logs.pm.in
  lib/App/FargateStack/Route53.pm.in
  ```
* This module contains the documentation, which is also used by
  `app-fargatestack help`.
  ```
  lib/App/FargateStack/Pod.pm.in
  ```
* This module contains the constants used by the project.
  ```
  lib/App/FargateStack/Constants.pm.in
  ```
* This module implements the checks for `app-fargatestack check-permissions` and delegates the legacy checker entry point to the main CLI
  ```
  lib/App/FargateStack/Checker.pm.in
  ```
* This module contains the `init()` method that reads the
  configuration file and initializes the framework.
  ```
  lib/App/FargateStack/Init.pm.in
  ```
* This module contains helper methods for parsing the configuration
  file and creating the autoscaling
  configuration.
  ```
  lib/App/FargateStack/AutoscalingConfig.pm.in
  ```
* This module tags the resources of a stack, so that teardown only removes
  what the stack created.
  ```
  lib/App/FargateStack/Ownership.pm.in
  ```

## `lib/App/FargateStack/Builder`

* This module provides utilities for the entire project.
  ```
  lib/App/FargateStack/Builder/Utils.pm.in
  ```
* These modules actually build the AWS resources.
  ```
  lib/App/FargateStack/Builder/Autoscaling.pm.in
  lib/App/FargateStack/Builder/Certificate.pm.in
  lib/App/FargateStack/Builder/Cluster.pm.in
  lib/App/FargateStack/Builder/EFS.pm.in
  lib/App/FargateStack/Builder/Events.pm.in
  lib/App/FargateStack/Builder/HTTPService.pm.in
  lib/App/FargateStack/Builder/IAM.pm.in
  lib/App/FargateStack/Builder/LogGroup.pm.in
  lib/App/FargateStack/Builder/S3Bucket.pm.in
  lib/App/FargateStack/Builder/Secrets.pm.in
  lib/App/FargateStack/Builder/SecurityGroup.pm.in
  lib/App/FargateStack/Builder/Service.pm.in
  lib/App/FargateStack/Builder/SQSQueue.pm.in
  lib/App/FargateStack/Builder/TaskDefinition.pm.in
  lib/App/FargateStack/Builder/WafV2.pm.in
  ```

## `t`

This directory contains the unit and regression tests. To run only the
tests, use `make test`.

## `smoke-tests`

These tests create and delete resources in your AWS account. See
[smoke-tests/README.md](smoke-tests/README.md).

[Back to Table of Contents](#table-of-contents)

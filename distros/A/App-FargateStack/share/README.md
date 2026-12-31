# Table of Contents

* [NAME](#name)
* [SYNOPSIS](#synopsis)
* [INSTALLATION](#installation)
* [DESCRIPTION](#description)
* [VERSION](#version)
* [CURRENT STATUS OF `App::FargateStack`](#current-status-of-appfargatestack)
  * [Caveats](#caveats)
* [FEATURES](#features)
* [METHODS AND SUBROUTINES](#methods-and-subroutines)
* [USAGE](#usage)
  * [Commands](#commands)
  * [Options](#options)
  * [Notes](#notes)
* [OVERVIEW](#overview)
  * [Additional Features](#additional-features)
  * [Minimal Configuration](#minimal-configuration)
  * [Web Applications](#web-applications)
  * [Adding or Changing Resources](#adding-or-changing-resources)
  * [Configuration as State](#configuration-as-state)
* [CLI OPTION DEFAULTS](#cli-option-defaults)
  * [AWS Credentials](#aws-credentials)
  * [AWS Credentials for DNS](#aws-credentials-for-dns)
    * [Create a Role for DNS](#create-a-role-for-dns)
    * [Environment Variables](#environment-variables)
  * [Disabling and Resetting](#disabling-and-resetting)
  * [Notes](#notes)
* [COMMAND LIST](#command-list)
  * [Configuration File Naming](#configuration-file-naming)
  * [Command Logging](#command-logging)
  * [Command Descriptions](#command-descriptions)
    * [help](#help)
    * [add-scaling-policy](#add-scaling-policy)
    * [add-scheduled-action](#add-scheduled-action)
    * [delete-scaling-policy](#delete-scaling-policy)
    * [delete-scheduled-action](#delete-scheduled-action)
    * [apply](#apply)
    * [check-permissions](#check-permissions)
    * [check-vpcs](#check-vpcs)
    * [create-stack](#create-stack)
      * [Service clause grammar](#service-clause-grammar)
      * [Output](#output)
      * [Options](#options)
      * [Exit Status](#exit-status)
      * [NOTES](#notes)
    * [deploy-image](#deploy-image)
    * [deploy-service](#deploy-service)
    * [delete-daemon](#delete-daemon)
    * [delete-schedule](#delete-schedule)
    * [delete-task](#delete-task)
    * [delete-http-service](#delete-http-service)
    * [destroy](#destroy)
    * [disable-scheduled-task](#disable-scheduled-task)
    * [enable-scheduled-task](#enable-scheduled-task)
    * [list-tasks](#list-tasks)
    * [list-zones](#list-zones)
    * [logs](#logs)
    * [show](#show)
    * [plan](#plan)
    * [redeploy](#redeploy)
    * [register-task](#register-task)
    * [remove-service](#remove-service)
    * [run-task](#run-task)
    * [state](#state)
    * [reset-history](#reset-history)
    * [status](#status)
    * [stop-task](#stop-task)
    * [stop-service](#stop-service)
    * [start-service](#start-service)
    * [tasks](#tasks)
    * [update-policy](#update-policy)
    * [update-service](#update-service)
    * [update-target](#update-target)
    * [version              ](#version)
  * [Notes on Deletion of Resources](#notes-on-deletion-of-resources)
* [DEPLOYMENT WORKFLOW GUIDE](#deployment-workflow-guide)
  * [How to Use This Matrix](#how-to-use-this-matrix)
  * [Notes on the Workflow](#notes-on-the-workflow)
* [CLOUDWATCH LOG GROUPS](#cloudwatch-log-groups)
  * [Log Group Notes](#log-group-notes)
* [IAM PERMISSIONS](#iam-permissions)
  * [Task Execution Role vs. Task Role](#task-execution-role-vs-task-role)
  * [Task Names](#task-names)
  * [Single IAM Task Role](#single-iam-task-role)
  * [Policy Management](#policy-management)
* [SECURITY GROUPS](#security-groups)
* [FILESYSTEM SUPPORT](#filesystem-support)
  * [Field Descriptions](#field-descriptions)
  * [Additional Notes](#additional-notes)
  * [Stack-managed EFS](#stack-managed-efs)
  * [EFS retention and deletion](#efs-retention-and-deletion)
* [CONFIGURATION](#configuration)
  * [GETTING STARTED](#getting-started)
    * [Prerequisites](#prerequisites)
    * [Step 1: Create a Configuration Stub](#step-1-create-a-configuration-stub)
    * [Step 2: Plan the Deployment (Dry Run)](#step-2-plan-the-deployment-dry-run)
    * [Step 3: Apply the Plan](#step-3-apply-the-plan)
    * [Step 4: Deploy and Start the Service](#step-4-deploy-and-start-the-service)
    * [Resource Configuration](#resource-configuration)
  * [VPC AND SUBNET DISCOVERY](#vpc-and-subnet-discovery)
  * [SUBNET SELECTION](#subnet-selection)
    * [Task placement and Availability Zones](#task-placement-and-availability-zones)
  * [REQUIRED SECTIONS](#required-sections)
  * [FULL SCHEMA OVERVIEW](#full-schema-overview)
    * [Managed State](#managed-state)
* [TASK SIZE](#task-size)
* [ENVIRONMENT VARIABLES](#environment-variables)
  * [Basic Usage](#basic-usage)
  * [Container Commands](#container-commands)
  * [Security Note](#security-note)
  * [Injecting Secrets from Secrets Manager](#injecting-secrets-from-secrets-manager)
  * [Environment Variable Best Practices](#environment-variable-best-practices)
* [SQS QUEUES](#sqs-queues)
  * [Basic Queue Configuration](#basic-queue-configuration)
  * [Customizing IAM Permissions](#customizing-iam-permissions)
    * [Example](#example)
  * [Default Queue Attributes](#default-queue-attributes)
  * [Queue Attribute and DLQ Reconciliation](#queue-attribute-and-dlq-reconciliation)
  * [Queue Retention and Deletion](#queue-retention-and-deletion)
  * [IAM Policy Updates for Queues](#iam-policy-updates-for-queues)
* [SCHEDULED TASKS](#scheduled-tasks)
  * [Scheduling a Task](#scheduling-a-task)
  * [Running an Adhoc Task](#running-an-adhoc-task)
  * [Services vs Tasks](#services-vs-tasks)
* [S3 BUCKETS](#s3-buckets)
  * [Basic Bucket Configuration](#basic-bucket-configuration)
  * [Restricted Bucket Access](#restricted-bucket-access)
  * [IAM Based Bucket Access Enforcement](#iam-based-bucket-access-enforcement)
  * [Using Existing Buckets](#using-existing-buckets)
  * [Bucket Retention and Deletion](#bucket-retention-and-deletion)
* [HTTP SERVICES](#http-services)
  * [Overview](#overview)
  * [Behavior by Task Type](#behavior-by-task-type)
  * [Architecture](#architecture)
  * [Example Minimal Configuration](#example-minimal-configuration)
  * [Application Load Balancer](#application-load-balancer)
    * [Port and Listener Rules](#port-and-listener-rules)
    * [Target Health Checks](#target-health-checks)
  * [ACM Certificate Management](#acm-certificate-management)
  * [AWS WAF Support](#aws-waf-support)
    * [Enabling WAF Protection](#enabling-waf-protection)
    * [Configuring Managed Rules](#configuring-managed-rules)
      * [Rule Set Keywords](#rule-set-keywords)
      * [Rule Bundles](#rule-bundles)
    * [The Bootstrap Process (First Run)](#the-bootstrap-process-first-run)
    * [Ongoing Management (Subsequent Runs)](#ongoing-management-subsequent-runs)
    * [Conflict and Drift Management](#conflict-and-drift-management)
    * [Estimated Cost](#estimated-cost)
  * [Roadmap for HTTP Services](#roadmap-for-http-services)
* [AUTOSCALING](#autoscaling)
  * [Overview](#overview)
  * [Enabling Autoscaling](#enabling-autoscaling)
  * [Configuration Parameters](#configuration-parameters)
  * [Example: Scaling on CPU Utilization](#example-scaling-on-cpu-utilization)
  * [Example: Scaling on ALB Requests](#example-scaling-on-alb-requests)
  * [Scheduled Scaling Configuration](#scheduled-scaling-configuration)
  * [Example: Combined Metric and Scheduled Scaling](#example-combined-metric-and-scheduled-scaling)
  * [Drift Detection and Management](#drift-detection-and-management)
    * [The `autoscaling` keyword](#the-autoscaling-keyword)
* [CURRENT LIMITATIONS](#current-limitations)
* [TROUBLESHOOTING](#troubleshooting)
  * [Check the environment first](#check-the-environment-first)
  * [Warning: task placed in a public subnet](#warning-task-placed-in-a-public-subnet)
  * [Why does my task fail with a "ResourceInitializationError" message?](#why-does-my-task-fail-with-a-resourceinitializationerror-message)
  * [My task failed to start and the reason is unclear](#my-task-failed-to-start-and-the-reason-is-unclear)
  * [My scheduled task never starts](#my-scheduled-task-never-starts)
  * [My HTTP/HTTPS service is not reachable](#my-httphttps-service-is-not-reachable)
  * [Why is my task or service still using an old image?](#why-is-my-task-or-service-still-using-an-old-image)
* [ROADMAP](#roadmap)
* [FAQ](#faq)
  * [Can I configure multiple tasks and daemons in the same cluster using a single configuration file?](#can-i-configure-multiple-tasks-and-daemons-in-the-same-cluster-using-a-single-configuration-file)
  * [Do I need to know (or install) Perl to use this?](#do-i-need-to-know-or-install-perl-to-use-this)
  * [Can I modify the generated task definition file manually?](#can-i-modify-the-generated-task-definition-file-manually)
  * [Will App::FargateStack delete resources it doesn't manage?](#will-appfargatestack-delete-resources-it-doesnt-manage)
  * [How can I contribute?](#how-can-i-contribute)
* [BACKGROUND](#background)
* [HOW IT WORKS](#how-it-works)
  * [Native AWS API Clients](#native-aws-api-clients)
  * [The YAML File as a State Record](#the-yaml-file-as-a-state-record)
  * [Intermediate Artifacts](#intermediate-artifacts)
* [ADDITIONAL RESOURCES](#additional-resources)
* [CONTRIBUTING](#contributing)
* [SEE ALSO](#see-also)
* [AUTHOR](#author)
* [LICENSE](#license)

# NAME

App::FargateStack - deploy containers to AWS Fargate from a short YAML file

# SYNOPSIS

Generate a starter configuration, review the plan, provision the
infrastructure, then launch a one-shot task. The example assumes the
hello-world image has been published to ECR in your selected account
and region.

    export AWS_PROFILE=my-profile
    export AWS_DEFAULT_REGION=us-east-1

    app-fargatestack check-permissions
    app-fargatestack create-stack my-stack task:helloworld image:app-fargatestack-helloworld env:RUN_ONCE=1
    app-fargatestack -c my-stack.yml plan
    app-fargatestack -c my-stack.yml apply
    app-fargatestack -c my-stack.yml run-task helloworld

Review the resulting YAML for additional configuration and resource IDs.
The checker is advisory; provisioning requires suitable AWS permissions
and resources incur charges. See ["GETTING STARTED"](#getting-started) and the
[App::FargateStack tutorials](https://app-fargatestack.tbcdevelopmentgroup.com/tutorial/index.html)
for complete deployment walkthroughs.

# INSTALLATION

You need Perl 5.16 or later, a C compiler, `make`, and the development
libraries for OpenSSL, expat and libzip. On Debian or Ubuntu:

    sudo apt-get install -y build-essential cpanminus libssl-dev libexpat1-dev libzip-dev

    sudo cpanm --mirror-only \
      --mirror https://cpan.openbedrock.net/orepan2 \
      --mirror https://cpan.metacpan.org \
      App::FargateStack

You need both mirrors. The classes that call AWS, such as
`Amazon::API::ECS`, are not on CPAN. They come from the first mirror and
everything else comes from CPAN. To verify the classes before you install
them, see
[Signatures & Provenance](https://cpan.openbedrock.net/signature/index.html).

To use App::FargateStack without installing Perl modules, use the Docker
image. See the [website](https://app-fargatestack.tbcdevelopmentgroup.com).

# DESCRIPTION

**App::FargateStack** is a lightweight deployment framework for Amazon
ECS on Fargate.  It enables you to define and launch containerized
services with minimal AWS-specific knowledge and virtually no
boilerplate. Designed to simplify cloud infrastructure without
sacrificing flexibility, the framework lets you declaratively specify
tasks, IAM roles, log groups, secrets, and networking in a concise
YAML configuration.

By automating the orchestration of ALBs, security groups, EFS mounts,
CloudWatch logs, and scheduled or daemon tasks, **App::FargateStack**
reduces the friction of getting secure, production-grade workloads
running in AWS. You supply a config file, and the tool intelligently
discovers or provisions required resources.

It supports common service types such as HTTP, HTTPS, daemon, and cron
tasks, and handles resource scoping, role-based access, and health
checks behind the scenes.  It assumes a reasonable AWS account layout
and defaults, but gives you escape hatches where needed.

**App::FargateStack** is ideal for developers who want the power of ECS
and Fargate without diving into the deep end of Terraform,
CloudFormation, or the AWS Console.

# VERSION

This documentation corresponds to version 1.1.2.

# CURRENT STATUS OF `App::FargateStack`

The release of version _1.1.x_ marks the first production-ready release.

Issues or feature requests can be submitted via
[GitHub](https://github.com/rlauer6/App-FargateStack/issues).

## Caveats

- Deploying resources using this framework may result in AWS charges.
- This software is provided "as is", without warranty of any kind.
Use at your own risk.

# FEATURES

- Minimal configuration: launch a Fargate service with just a task name
and container image
- Supports multiple task types: HTTP, HTTPS, daemon, scheduled
- Automatic resource provisioning: IAM roles, log groups, target groups,
listeners, etc.
- Discovers and reuses existing AWS resources when available (e.g.,
VPCs, subnets, ALBs)
- Secret injection from AWS Secrets Manager
- CloudWatch log integration with configurable retention
- Optional EFS volume support (per-task configuration)
- Public or private service deployment (via ALB in public subnet or
internal-only)
- Built-in service health check integration
- Automatic IAM role and policy generation based on configured resources
- Optional HTTPS support with ACM certificate discovery and creation
- Optional support for adding AWS WAF support for your HTTPS site
- Native Perl AWS clients - no AWS CLI required for provisioning
- Convenient CLI: start, stop, update, and tail logs for any service
- Scheduled and metric based autoscaling

# METHODS AND SUBROUTINES

This class is implemented as a modulino and is not designed for traditional 
object-oriented use. As such, this section is intentionally omitted.

# USAGE

    app-fargatestack [options] command [arguments]

## Commands

    Command                  Arguments                                Description
    -------                  ---------                                -----------
    add-scaling-policy       [task] metric value ...                  configure metric scaling
    add-scheduled-action     [task] name start end days ...           configure scheduled scaling
    apply                                                             provision resources
    check-permissions        [role-name ...]                          check environment and permissions
    check-vpcs                                                        show what each VPC can run
    create-stack             app-name service-clauses...              generate starter YAML
    delete-daemon            task-name                                delete daemon resources
    delete-http-service      task-name                                delete web workload resources
    delete-scaling-policy    [task-name]                              delete metric scaling policy
    delete-schedule          task-name                                delete scheduled task resources
    delete-scheduled-action  [action-name]                            delete scaling window
    delete-service           service-name                             remove ECS service
    delete-task              task-name                                delete task resources
    deploy-image             repository[:tag]                         publish image to ECR
    deploy-service           [service-name] [count]                   create ECS service
    destroy                                                           tear down stack
    disable-scheduled-task   [task-name]                              disable schedule
    enable-scheduled-task    [task-name]                              enable schedule
    help                     [subject]                                display help
    list-tasks               [running|stopped]                        list ECS tasks
    list-zones               domain                                   list hosted zones
    logs                     [task-name] [start [end]]                display/follow logs
    plan                                                              preview provisioning
    redeploy                 [service-name]                           force service deployment
    register-task            [task-name]                              register generated task definition
    remove-service           service-name                             remove ECS service
    reset-history                                                     forget the current stack
    run-task                 [task-name]                              launch one-shot task
    show                     cloudtrail-events task start [end]       inspect scheduled launches
    start-service            [service-name] [count]                   start service
    state                    [config-file]                            show/select current stack
    status                   [service-name]                           show service status
    stop-service             [service-name]                           stop service
    stop-task                [task-arn|task-id|task-name]             stop running task
    tasks                                                             summarize stack tasks
    update-policy                                                     deprecated; use --no-cache
    update-service           [service-name]                           use latest task definition
    update-target            [task-name]                              update scheduled target
    version                                                           display version

Aliases: `create-service` for `deploy-service` and
`delete-autoscaling-policy` for `delete-scaling-policy`.
See ["COMMAND LIST"](#command-list) for detailed descriptions.

## Options

    -h, --help                  display help
    -c, --config FILE           stack configuration file
    --cache, --no-cache         reuse cached discovery (default: cache)
    --color, --no-color         colorize output (default: color)
    --confirm-all               confirm individual resource deletions
    -C, --create-alb            create rather than discover an ALB
    -d, --dryrun, --dry-run     preview supported operations (see Notes)
    -f, --force                 context-specific override
    -H, --history, --no-history use the last config file (default: history)
    --log-level LEVEL           trace, debug, info, warn, error
    --log-time, --no-log-time   show log timestamps (default: log-time)
    --log-wait, --no-log-wait   follow logs (default: log-wait)
    --log-poll-time SECONDS     log polling interval (default: 5)
    -m, --max-events NUMBER     service events to display (default: 5)
    --output text|json          output format where supported
    --no-profile               ignore profiles (see AWS Credentials)
    -p, --profile PROFILE       AWS profile
    --purge-config              remove deleted workload entries
    -r, --region REGION         AWS region
    -R, --route53-profile NAME  separate DNS account profile
    --dns-profile NAME          alias for --route53-profile
    -s, --skip-register         skip task registration
    --subnet-id ID              subnet selection for run-task
    -t, --task-timeout SECONDS  run-task wait limit (default: 300)
    -u, --update, --no-update   update configuration (default: update)
    -U, --unlink, --no-unlink   remove temporary files (default: unlink)
    -w, --wait, --no-wait       wait for one-shot task (default: wait)
    -v, --version               display version

Checker-specific options (all enabled by default):

    --dns, --no-dns
    --https, --no-https
    --check-secrets, --no-check-secrets

## Notes

Use `help help` to list help subjects and `help command-name` to
display a specific command. The default logging level varies by command.
Debug enables native API diagnostics; trace includes detailed request
and response data and may expose secrets.

Use `plan` for an AWS read-only preview of provisioning. It can update
local configuration and generate JSON files. Use `--no-update` when
you do not wish to update the YAML. `--dry-run` is an alias for
`--dryrun`. Dry-run is supported by plan, deploy-image, deploy-service,
run-task, register-task, update-target, enable-scheduled-task,
disable-scheduled-task, delete-daemon, delete-http-service,
delete-schedule, delete-service, delete-task, remove-service and destroy.
Other commands reject the option before stack initialization.
Use `plan` instead of `apply --dry-run`.

The live STS account is verified before using a stack configuration,
even when cached discovery is enabled. An account mismatch is an error;
use a configuration belonging to the selected account.

Cached resource identifiers are not a live inventory. Use
`--no-cache plan` to rediscover supported resources when necessary.

Provisioning does not start HTTP, HTTPS or daemon services. Use
`deploy-service` after apply. Scheduled tasks are configured by apply;
one-shot tasks are launched using `run-task`.

Use `--force` only with an understanding of the individual command.
It does not universally disable safety checks. See destroy and Notes
on Deletion of Resources for retention and confirmation behavior.

# OVERVIEW

_NOTE: This is a brief introduction to `App::FargateStack`. To see a 
list of topics providing more detail use the `help help` command._

The `App::FargateStack` framework, as its name implies provides
developers with a tool to create Fargate tasks and services. It has
been designed to make creating and launching Fargate based services as
simple as possible. Accordingly, it provides logical and pragmatic
defaults based on the common uses for Fargate based applications. You
can however customize many of the resources being built by the script.

Using a YAML based configuration file, you specify your required
resources and their attributes, run the `app-fargatestack` script and
launch your application.

Using this framework you can:

- ...build internal or external facing HTTP services that:
    - ...automatically provision certificates for external facing web applications
    - ...use an existing or create a new internal or external facing application load balancer (ALB).
    - ...automatically create an alias record in Route 53 for your domain
    - ...create a listener rule to redirect port 80 requests to 443 
- ...create queues and buckets to support your application
- ...use a dryrun mode to report the resources that will be built
before building them
- ...run `app-fargatestack` multiple times (idempotency)
- ...create daemon services
- ...create scheduled tasks
- ...execute adhoc jobs

## Additional Features

- inject secrets into the container's environment using a simple
syntax (See ["Injecting Secrets from Secrets Manager"](#injecting-secrets-from-secrets-manager))
- detection and re-use of existing resources like EFS files systems, load balancers, buckets and queues
- automatic IAM role and policy generation based on configured resources
- define and launch multiple independent Fargate tasks and services under a single stack
- automatic creation of log groups with customizable retention period
- discovery of existing environment to intelligently populate configuration defaults
- automatically create a minimal Fargate app/service config from shorthand
- support for scheduled and metric based [autoscaling](#autoscaling)

## Minimal Configuration

Getting a Fargate task up and running requires that you provision and
configure multiple AWS resources. Stitching it together using
**Terraform** or **CloudFormation** can be tedious and time consuming,
even if you know what resources to provision AND how to stitch it
together.

The motivation behind writing this framework was to take the drudgery
of writing declarative resource generators for all of the resources required
to run a simple task, create basic web applications or RESTful
APIs. Instead, we wanted a framework that covered 90% of our use cases
while allowing our development workflow to go something like:

- Create a Docker image that implements our worker, web app or API
- Create a minimal configuration file that describes our application
- Execute the framework's script and create the necessary AWS infrastructure
- Launch the http server, daemon, scheduled task, or adhoc worker

Of course, this is only a "good idea" if creating the initial
configuration file is truly minimal, otherwise it becomes an exercise
similar to using Terraform or CloudFormation. So what is the minimum
amount of configuration to inform our framework so it can create our
Fargate worker? How's this for minimal?

    ---
    app:
      name: my-stack
    tasks:
      my-worker:
        type: task
        image: my-worker:latest
        schedule: cron(50 12 * * ? *)

_TIP: You can use the ["create-stack"](#create-stack) command to create minimal
configuration files for various Fargate application scenarios._

Using this minimal configuration and running `app-fargatestack` like this:

    app-fargatestack plan

...the framework would create the following resources in your VPC:

- a cluster named `my-stack-cluster`
- a security group for the cluster
- an IAM role for the the cluster
- an IAM  policy that has permissions enabling your worker
- an ECS task definition that describes your task
- a CloudWatch log group
- an EventBridge target event
- an IAM role for EventBridge
- an IAM policy for EventBridge
- an EventBridge rule that schedules the worker

...so as you can see, rolling all of this by hand could be a daunting
task and one made even more difficult when you decide to use other AWS
resources inside your task like buckets, queues or an EFS file
system!

## Web Applications

Creating a web application using a minimal configuration works too. To
build a web application you can start with this minimal configuration:

    ---
    app:
      name: my-web-app
    domain: my-web-app.example.com
    tasks:
      apache:
        type: https
        image: my-web-app:latest

This will create an externally facing web application for you with
these resources:

- A certificate for your domain
- A Fargate cluster
- IAM roles and policies
- A listener and listener rules
- A CloudWatch log group
- Security groups
- A target group
- A task definition
- An ALB if one is not detected

Once again, launching a Fargate service requires a
lot of fiddling with AWS resources! Getting all of the plumbing
installed and working requires a lot of what and how knowledge.

## Adding or Changing Resources

Adding or updating resources for an existing application should also
be easy. Updating the infrastructure should just be a matter of
updating the configuration and re-running the framework's script. When
you update the configuration the `App::FargateStack` will detect the
changes and update the necessary resources.

Currently the framework supports adding a single SQS queue, a single
S3 bucket, volumes using EFS mount points, environment variables and
secrets from AWS Secrets Manager.

    bucket:
      name: my-worker-bucket
      paths:
        - "*"
    queue:
      name: my-worker-queue
    tasks:
      my-worker:
        image: my-worker:latest
        command: /usr/local/bin/my-worker.pl
        type: task
        schedule: cron(00 15 * * ? *)
        environment:
          ENVIRONMENT: prod
        secrets:
          - /my-stack/db_password:DB_PASSWORD
        efs:
          id: fs-abcde12355
          path: /
          mount_point: /mnt/my-worker

Adding new resources would normally require you to update your
policies to allow your worker to access these resource. However, the
framework automatically detects that the policy needs to be updated
when new resources are added (even secrets) and takes care of that for
you.

See `app-fargatestack help configuration` for more information about
resources and options.

## Configuration as State

The YAML file contains both desired configuration and the resource
identifiers discovered or provisioned by the framework. Plan normally
adds discovered values and defaults; apply saves details of newly
created resources. Later commands use this state to identify the
resources associated with the stack.

This provides a single view of the application, not a continuously
updated inventory of all AWS resources.

# CLI OPTION DEFAULTS

The CLI remembers the last configuration file that you used in
`.fargatestack/defaults.json` in the current working directory, so that
you do not need `--config` for each command. If you have more than one
stack in a directory, use `state` to see which one is current.

This is the only value that is saved. The profile, DNS profile and region
of a stack are in its configuration file, where `plan` and `apply`
record them. Versions before 1.1.2 also saved these, and the maximum
number of service events, in `defaults.json`. Those values are no longer
used.

The region is the one in the configuration file. If there is none, it is
`--region`, `AWS_DEFAULT_REGION`, or us-east-1.

## AWS Credentials

The first of these that is set selects the credentials:

1. `--profile`
2. `profile` in the configuration file
3. `AWS_PROFILE`
4. `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`, with
`AWS_SESSION_TOKEN` for temporary credentials
5. The `default` profile, if you have one. You will see a warning.
6. The role of the container or EC2 instance

If there are no profiles at all, for example in a container, the
credentials in the environment replace the `profile` in the configuration
file. You will see a warning.

Use `--no-profile` to use the credentials in the environment even if a
profile is set in the configuration file. A profile is only recorded in
the configuration file if it was used.

## AWS Credentials for DNS

Many companies have a separate account for managing DNS. If the account
that you are working in does not manage its own DNS, you need to select a
profile or environment credentials that can use the Route 53 API in the
account that does.

The first of these that is set selects the credentials that are used for
Route 53:

1. `--dns-profile` (or `--route53-profile`)
2. `AWS_ROUTE53_ACCESS_KEY_ID` and `AWS_ROUTE53_SECRET_ACCESS_KEY`,
with `AWS_ROUTE53_SESSION_TOKEN` for temporary credentials
3. `route53.profile` in the configuration file
4. The credentials that are used for the stack

`plan` and `apply` show which credentials are used for Route 53.

### Create a Role for DNS

Best practice is to create a role specifically for managing DNS, so that
`App::FargateStack` cannot do anything else in that account. In this
example the stack is in the `sandbox` account and DNS is in the `prod`
account. Use a `prod` profile that has IAM permissions to create the role.

First, create the role with a trust policy that allows your `sandbox`
user to assume it. Replace `SANDBOX_ACCOUNT` and `YOUR_USER`. This
command shows the ARN of your user:

    aws sts get-caller-identity --profile sandbox

    cat >trust.json <<'EOT'
    {
      "Version": "2012-10-17",
      "Statement": [
        { "Effect": "Allow",
          "Principal": { "AWS": "arn:aws:iam::SANDBOX_ACCOUNT:user/YOUR_USER" },
          "Action": "sts:AssumeRole" }
      ]
    }
    EOT

    aws iam create-role \
      --profile prod \
      --role-name fargatestack-dns \
      --assume-role-policy-document file://trust.json

Then set the permissions of the role. `App::FargateStack` only requires
four. Replace `YOUR_ZONE_ID`, or use a list if you have more than one
zone. The role can change any record in these zones.

    cat >route53-policy.json <<'EOT'
    {
      "Version": "2012-10-17",
      "Statement": [
        { "Effect": "Allow",
          "Action": "route53:ListHostedZones",
          "Resource": "*" },
        { "Effect": "Allow",
          "Action": [
            "route53:GetHostedZone",
            "route53:ListResourceRecordSets",
            "route53:ChangeResourceRecordSets"
          ],
          "Resource": [ "arn:aws:route53:::hostedzone/YOUR_ZONE_ID" ] }
      ]
    }
    EOT

    aws iam put-role-policy \
      --profile prod \
      --role-name fargatestack-dns \
      --policy-name route53 \
      --policy-document file://route53-policy.json

Your sandbox user also needs a policy, in the sandbox account, that
allows sts:AssumeRole for this role. AdministratorAccess and
PowerUserAccess already include it.

Finally, add a profile for the role to `~/.aws/config` and test it:

    [profile dns]
    role_arn       = arn:aws:iam::PROD_ACCOUNT:role/fargatestack-dns
    source_profile = sandbox

    aws route53 list-hosted-zones --profile dns

    app-fargatestack plan --dns-profile dns

### Environment Variables

The `AWS_ROUTE53_*` variables are for environments that do not have
profiles, such as a container. They are only used for Route 53, and are
not recorded in the configuration file. To set them from a profile:

    eval "$(aws configure export-credentials --profile dns --format env | \
      sed 's/AWS_/AWS_ROUTE53_/')"

or, using `amazon-credentials` version 2.1.0 or later:

    eval "$(amazon-credentials --profile dns --prefix AWS_ROUTE53_)"

## Disabling and Resetting

Use `--no-history` to ignore the saved filename and leave it unchanged.
The `state` command always uses it.
The `create-stack` command saves the filename of the new configuration.
Use `state` to select a different configuration file and
`reset-history` to clear the saved filename.

## Notes

The standalone `check-permissions` and `deploy-image` commands do
not read or update stack history. They accept `AWS_REGION` in
addition to `AWS_DEFAULT_REGION`. Specify `--profile` and
`--region` explicitly when checking or publishing to a different
AWS account.

History is a convenience, not a record of provisioned AWS resources.
Review the effective profile, region and configuration before
provisioning or deleting resources.

# COMMAND LIST

    app-fargatestack [options] command [arguments]

## Configuration File Naming

Use `--config FILE` to choose a YAML file. Otherwise, the CLI uses
the saved configuration filename (if history is enabled),
`FARGATE_STACK_CONFIG`, or `fargate-stack.yml`, in that order.
Standalone commands such as check-permissions and deploy-image do not
require a configuration. For create-stack, the config option names the
output file rather than an input file.

## Command Logging

Progress messages are written to STDERR. Commands such as plan and
apply normally log at info level; commands producing informational
output use a quieter default. Use `--log-level debug` for native API
diagnostics, or trace for detailed requests and responses that may
expose sensitive data. Use `--no-color` to disable colored output.

## Command Descriptions

### help

    help [subject]

Display general help or help for a specific command or topic. Use
`help help` for the subject index. If an exact subject is unavailable,
the implementation can match a shortened topic.

    app-fargatestack help cloudwatch

### add-scaling-policy

    add-scaling-policy [task] cpu|requests value [min-capacity max-capacity [scale-out-cooldown scale-in-cooldown]]

Add a target-tracking policy to the YAML for an HTTP, HTTPS or daemon
service. Use CPU utilization or, for an ALB-backed HTTP/HTTPS service,
requests per target. Capacity defaults to 1/2; cooldowns default to
60 seconds out and 300 seconds in. Review with plan and apply to
configure the policy in AWS.

    app-fargatestack add-scaling-policy apache cpu 60 1 3

### add-scheduled-action

    add-scheduled-action [task] name start-time end-time days min-capacity max-capacity

Add a scheduled scaling window to the YAML for a service. Times use
MM:HH in UTC (minutes first). Days may be a single day or a range
such as MON-FRI, with Sunday=1 through Saturday=7.

Both capacity arguments are required tuples: the first value is
used at the start of the window and the second at its end.
With no metric-based policy, minimum and maximum capacity must
match at each boundary. With a metric policy, the scheduled maximum
must not exceed its configured maximum.

    app-fargatestack add-scheduled-action apache business_hours 30:12 30:21 MON-FRI 2/1 2/1

Review with plan and apply. This changes service capacity; it does not
schedule a one-shot task.

### delete-scaling-policy

    delete-scaling-policy [task-name]

Remove the metric-based scaling policy from AWS and the YAML after
confirmation (unless force is specified). The alias
`delete-autoscaling-policy` is also accepted. Scheduled actions are
managed separately.

### delete-scheduled-action

    delete-scheduled-action [action-name]

Delete both AWS scheduled actions associated with the named scaling
window, then remove that window from the YAML. The name must identify
the intended schedule; it can be omitted if there is exactly one.
These two delete commands make live AWS changes and reject
`--dry-run`.

### apply

    apply

Provision or update infrastructure from the current YAML. Generates
task definition JSON and registers new or changed definitions in ECS.
Updates the YAML with resource details. HTTP, HTTPS and daemon services
are deployed separately; scheduled rules are configured during apply.

Use plan to preview changes before apply. Apply rejects `--dry-run`
and requires configuration updates to be enabled.

### check-permissions

    check-permissions [role-name ...]

Run a read-only preflight check of credentials, regional networking,
common AWS list/describe permissions and IAM PassRole simulation where
target roles are supplied. No stack configuration is read or required.
The command does not create, modify or delete AWS resources. It is
advisory and does not automatically gate `plan` or `apply`.

    app-fargatestack --profile sandbox --region us-east-1 check-permissions

Optional positional arguments are exact IAM role names or paths (not ARNs)
for PassRole simulation against ECS tasks and EventBridge:

    app-fargatestack --profile sandbox check-permissions FargateExampleRole FargateExampleTaskRole

Without target roles PassRole reports WARN rather than simulating
invented roles. A denied or incomplete simulation requires review of the
actual roles and services. Simulation does not guarantee authorization.

Checker-specific options:

- `--no-dns`

    Skip Route 53 checks (enabled by default). Use `--route53-profile`
    or its alias `--dns-profile` for a separate DNS account. See
    ["AWS Credentials for DNS"](#aws-credentials-for-dns).

- `--no-https`

    Skip ACM checks (enabled by default).

- `--no-check-secrets`

    Skip Secrets Manager network checks (enabled by default). The checker
    does not read any secret values or validate task-role secret permissions.

The result includes PASS, WARN and FAIL rows and a YES, MAYBE or NO
capability summary for HTTP, HTTPS, scheduled tasks, one-shot tasks and
daemons. The Reason column names the checks that prevent a YES, and a
failed check shows the error returned by AWS.
A skipped required check yields MAYBE rather than YES; an
explicitly disabled DNS check is excluded from HTTP and HTTPS readiness.
Regional networking checks are preliminary: they look for candidate
VPCs and common NAT or endpoint prerequisites within a VPC, not proof
that individual subnet routes, security groups or endpoint policies
permit access. A successful list or describe call does not prove write
permissions.

Without a NAT gateway or the common endpoints, the Egress check fails and
workloads report NO. One-shot tasks report MAYBE if a candidate VPC has an
internet gateway, because `run-task --subnet-id` can place them in a
public subnet.

Exit codes:

    0  All performed checks PASS
    1  At least one WARN and no FAIL
    2  At least one FAIL

Use the same command via `app-fargatestack-docker` for the Docker CLI
image. The former checker entry point and Docker checker wrapper remain
available for compatibility (`--secrets` and `--no-secrets` are accepted
by the former Perl entry point).

### check-vpcs

    check-vpcs

Show every VPC in the region and the kinds of tasks and services that a new
stack could run in it. No stack configuration is read or required, and
nothing is changed.

    app-fargatestack --profile sandbox --region us-east-1 check-vpcs

    | VPC          | Name          | Private | Public | Can run                     | To run more, add         |
    | vpc-11111111 | sandbox       | 4 (NAT) |      4 | all                         |                          |
    | vpc-22222222 | (AWS default) | 0       |      3 | one-shot *                  | private subnets, with... |
    | vpc-33333333 | small         | 1 (NAT) |      1 | one-shot, scheduled, daemon | subnets in a second zone |
    | vpc-44444444 | old           | 0       |      0 | none                        | endpoint: logs           |

The subnets are counted by where they are routed. A gateway that no subnet is
routed to does not count, and neither does an interface endpoint without
private DNS. The last column is the next step, not everything that could be
added. Use `--output json` for the details, including subnet IDs and
endpoints.

Most of the rules come from AWS:

- A task must be able to reach its image registry and CloudWatch Logs.
- Endpoints for `ecr.api`, `ecr.dkr`, `logs` and `s3` can replace a
NAT gateway, but they reach only images in ECR.
- A new load balancer needs subnets in two Availability Zones.
- A public load balancer needs public subnets.

One is a choice made by App::FargateStack: services and scheduled tasks run
only in private subnets, without a public IP address. AWS allows them in public
subnets. A `*` marks a VPC that could run more if it were not for that rule.

The security groups of the endpoints are not checked. They must allow port 443
from your tasks.

`plan` uses the same rules to select a VPC for a new stack.

### create-stack

    create-stack app-name service-clauses...

Generate a starter YAML configuration without AWS credentials or API
calls. The command checks clause syntax and consistency; resource
discovery and deployment validation are the responsibility of plan.
Review the resulting YAML before running plan.

#### Service clause grammar

Each clause begins with a workload type and name, followed by
key:value arguments:

    task:NAME       image:IMAGE
    scheduled:NAME  image:IMAGE schedule:EXPRESSION
    daemon:NAME     image:IMAGE
    http:NAME       image:IMAGE domain:FQDN
    https:NAME      image:IMAGE domain:FQDN

A scheduled clause produces a task with a schedule property.
You can also use task with a schedule. A stack may contain multiple
independent workloads, but only one HTTP or HTTPS service.

Specify the image for every workload. Image references are written
verbatim; repository discovery and image validation occur during
planning. Task names must be unique within a stack. Unknown clause
options and duplicate singleton options are rejected.

Optional clause arguments:

    env:NAME=VALUE               set an environment variable
    environment:NAME=VALUE       equivalent to env
    autoscaling:cpu[=VALUE]      enable CPU target tracking
    autoscaling:requests[=VALUE] enable ALB request target tracking
    waf:default                  enable default WAF rules
    waf:base,sql,-admin          choose WAF rule keywords
    efs:/MOUNT                   mount the stack's EFS filesystem
    efs:FILESYSTEM-ID:/MOUNT     mount an existing EFS filesystem
    queue:NAME                   use or create an SQS queue
    bucket:NAME                  use or create an S3 bucket

Any task can use `efs`, `queue` and `bucket`:

- `efs:/data` adds an EFS filesystem to the stack, named after the
application, and mounts it at `/data`. Other tasks with `efs:/MOUNT`
mount the same filesystem.

    Add `,readonly` to mount it read-only. An existing filesystem must accept
    connections from the stack. Add `,authorize_ingress` to let `apply` add
    the rule to its security groups:

        efs:fs-0123456789abcdef0:/data,readonly,authorize_ingress

    See ["FILESYSTEM SUPPORT"](#filesystem-support).

- A stack has one queue and one bucket. They are written at the root
of the configuration and every task in the stack can use them, so you only
need to name them once. Use `bucket:NAME,readonly` to only allow reading.
See ["SQS QUEUES"](#sqs-queues) and ["S3 BUCKETS"](#s3-buckets) for the other settings, such as a
dead letter queue.

Use autoscaling for HTTP/HTTPS and daemon services; requests applies
only to HTTP/HTTPS. WAF is available on HTTPS clauses. Edit the YAML
for additional parameters. Repeat env or environment to set multiple
variables. Values may be empty or contain colons and equals signs.
When a variable is repeated, the last value wins. Quote values
containing shell metacharacters or spaces.

Examples (assuming the example images have been published to ECR):

    app-fargatestack create-stack hello task:worker image:app-fargatestack-helloworld env:RUN_ONCE=1

    app-fargatestack create-stack nightly scheduled:report image:app-fargatestack-helloworld 'schedule:cron(0 10 * * ? *)' env:RUN_ONCE=1

    app-fargatestack create-stack web https:website image:app-fargatestack-http-test domain:website.example.com

    app-fargatestack create-stack reports \
      scheduled:nightly image:reports 'schedule:cron(0 2 * * ? *)' efs:/data queue:report-jobs \
      daemon:worker image:report-worker efs:/data,readonly bucket:my-finished-reports

    app-fargatestack create-stack mixed \
      daemon:worker image:app-fargatestack-helloworld \
      task:job image:app-fargatestack-helloworld env:RUN_ONCE=1

#### Output

Prints YAML to STDOUT with the application name and workload
definitions. By default also writes the YAML to APP-NAME.yml, or to
the explicitly specified configuration filename. An existing file
is not overwritten unless --force is supplied.

#### Options

    --config FILE             choose output filename
    --no-update               emit YAML without writing the YAML file
    --force                   permit overwriting an existing file
    --profile PROFILE         record AWS profile
    --region REGION           record AWS region
    --route53-profile PROFILE record DNS profile selection

Only explicitly supplied profile, region and DNS profile options are
recorded. The DNS profile is written as `route53.profile`;
`--dns-profile` is an alias for `--route53-profile`.
No account ID or discovered resources are added.

The new file becomes the default configuration, so you can run `plan`
without `--config`. Use `--no-history` to leave the default unchanged.

`--no-update` emits YAML without writing a configuration file or
making it the default, even if the output file exists.

#### Exit Status

Returns zero on success and nonzero on an error.

#### NOTES

Always quote schedule expressions in the shell. The generator is
a convenience, not a substitute for planning, validating resources
or reviewing the YAML.

### deploy-image

    deploy-image repository[:tag]

Publish a locally built Docker image to private ECR in the selected AWS
account and region. The repository is created if it does not exist. The tag
defaults to `latest`. No stack configuration or VPC is required; saved stack
history is not used. Select credentials and region with `--profile` and
`--region` or `AWS_PROFILE` and `AWS_REGION` (also `AWS_DEFAULT_REGION`).

    docker build -t my-app:latest .
    app-fargatestack --profile sandbox --region us-east-1 deploy-image my-app:latest

Docker must be available locally. Progress is sent to stderr; stdout contains
only the published ECR image digest. `--dryrun` resolves the destination
account without creating a repository, logging in or pushing an image.
The command does not build or deploy an ECS service.

### deploy-service

    deploy-service [service-name] [count]

When you provision an HTTP, HTTPS, or daemon service, the framework
sets up all the necessary infrastructure components -- but it **does not**
automatically create and start the ECS service.

Use this command to start the service:

    app-fargatestack deploy-service service-name

If the stack has exactly one service, you may omit its name.
The count defaults to the configured desired\_count or 1. To start
multiple tasks, include a count argument:

    app-fargatestack deploy-service service-name 2

If ECS rejects service creation because it cannot assume the task role,
the command retries the request for up to 75 seconds of backoff.
Other errors are reported immediately. See ["run-task"](#run-task).

### delete-daemon

    delete-daemon task-name

Deletes the AWS resources associated with a task of type
`daemon`. Consider removing the service
(["remove-service"](#remove-service)) or stopping the service
(["stop-service"](#stop-service)) if you do not want to delete the actual
resources.

See ["Notes on Deletion of Resources"](#notes-on-deletion-of-resources) for additional details.

### delete-schedule

    delete-schedule task-name

Deletes the AWS resources associated with a task of type `task` that
includes a `schedule:` key.

See ["Notes on Deletion of Resources"](#notes-on-deletion-of-resources) for additional details.

### delete-task

    delete-task task-name

Deletes the AWS resources associated with a task of type `task`.

See ["Notes on Deletion of Resources"](#notes-on-deletion-of-resources) for additional details.

### delete-http-service

Deletes the AWS resources associated with a task of type `http` or `https`.

An ALB is deleted only when ownership is established, it is not shared,
and retention is not enabled. Certificates are retained by default.

See ["Notes on Deletion of Resources"](#notes-on-deletion-of-resources) for additional details.

### destroy

Removes workload resources, then shared stack resources (log group,
IAM roles and policies, task security group and cluster). Before
deleting any resources, all services must be stopped, schedules
disabled and outstanding tasks stopped. Retention rules still apply.

Use `--force` to skip confirmation, or `--confirm-all` to confirm each
resource deletion. Neither option bypasses the preflight checks.
Declining an individual deletion aborts the operation.

After teardown, the task definitions in the YAML remain as reusable
configuration skeletons. `--purge-config` removes the deleted task
entries instead. It does not change which AWS resources are deleted.

Use `--dryrun` to review the resources to be removed without deleting
resources or purging configuration. If a deletion fails, correct the
problem and repeat the command using the updated configuration.

Individual workload deletion and `destroy` report removed or already
absent resources, intentionally retained resources (with reasons), and
remaining resources whose deletion was not confirmed. Dry runs report
proposed removals rather than successful deletions. A partial failure
still produces a summary and returns the original error.

The summary is based on the configuration and the results of operations
performed during teardown, not a fresh AWS inventory. A successful
deletion request may still be completing asynchronously. Verify
remaining resources and any continuing AWS charges.

### disable-scheduled-task

    disable-scheduled-task task-name

Use this command to disable a scheduled task.

If you omit `task-name`, the command will attempt to determine the
target task selecting the task of type `task` with a defined
`schedule:` key but only if exactly one such task is defined in
your configuration file.

### enable-scheduled-task

    enable-scheduled-task task-name

Use this command to enable a scheduled task.

If you omit `task-name`, the command will attempt to determine the
target task selecting the task of type `task` with a defined
`schedule:` key but only if exactly one such task is defined in
your configuration file.

### list-tasks

    list-tasks [stopped]

Lists running or stopped tasks and outputs a table of information about the tasks.

    Task Name
    Task Id
    Status
    Memory
    CPU
    Start Time
    Elapsed Time
    Stopped Reason

### list-zones

    list-zones domain-name

List visible hosted zones matching the specified domain. Use a
separate Route 53 profile when appropriate. Like other stack commands
this uses the stack configuration.

    app-fargatestack -c web.yml --route53-profile prod list-zones example.com

### logs

    logs [task-name] [start-time [end-time]]

Display CloudWatch log events across streams matching the stack/task
prefix, rather than a single most recent stream. The task can be
omitted for a single-task stack. The default is to continue polling;
use `--no-log-wait` for a bounded listing and
`--no-log-time` to hide CloudWatch timestamps.

    app-fargatestack -c web.yml --no-log-wait logs website 15m

Relative start times use Nd, Nh or Nm (days, hours, minutes ago).
Absolute dates and times can be provided as date/time strings.
An explicit end time limits the initial query; use no-log-wait for
historical windows. The default polling interval is five seconds.

### show

    show cloudtrail-events task-name start-time [end-time]

Inspect CloudTrail RunTask events for the stack's EventBridge role
and correlate successful launches with ECS task status where available.
Useful when a scheduled job never starts and nothing is logged.

    app-fargatestack -c nightly.yml show cloudtrail-events report 15m

The stack must still contain a scheduled event. Events can take time
to appear in CloudTrail. In a multi-schedule stack, the results are
filtered by the shared EventBridge role, not guaranteed to be exclusive
to the named task. Use `--output json` for structured results.

### plan

    plan

Discover the resources and report proposed changes without
provisioning. Generates or updates local task definition JSON and
normally updates configuration with discovered values and defaults.
Use no-cache to refresh supported cached resources, and no-update
to avoid changing the YAML.

### redeploy

    redeploy [service-name]

Request an ECS forced deployment using the service's current task
definition revision. This does not regenerate JSON or register a new
revision. For a definition that references a mutable image tag, use
this after publishing a new image under the same tag. If the definition
references a digest, redeploy cannot change that digest.

Use update-service instead to move the service to a newly registered
task definition. Redeploy changes the live service.

### register-task

    register-task [task-name]

Register a new revision from the existing taskdef-NAME.json file.
This does not regenerate the file from YAML. Run plan first if you
changed the YAML, or use apply to generate and register changed task
definitions automatically. Use explicit registration when you need
a new revision even if the JSON has not changed.

Do not hand-edit generated task definition JSON. After registration,
use update-service for an existing daemon or HTTP/HTTPS service.
For scheduled tasks, registration also updates the target when one exists.

### remove-service

    remove-service service-name

Deletes a running ECS service without removing any of the underlying
AWS resources.

If you simply want to stop the service temporarily, use the
`stop-service` command instead.

This command does not delete associated infrastructure such as the
target group, security group, or load balancer listener rules. To
delete those resources, see ["delete-daemon"](#delete-daemon) or
["delete-http-service"](#delete-http-service), depending on the task type.

### run-task

    run-task task-name

Launches a one-shot Fargate task. By default, the command waits for the
task to complete and streams the task's logs to STDOUT. Use the `--no-wait`
option to launch the task and return immediately.

The waiting command returns the container exit code. A launch failure,
wait timeout, or missing container exit code returns a nonzero status.
A timeout does not stop the running task. An unsuccessful log retrieval
also returns a nonzero status, preserving a nonzero container exit code.
Without waiting, a successful launch returns zero.

New IAM roles may take time to become available to ECS. If ECS explicitly
rejects the launch because it cannot assume a role, the command retries
after delays of 5, 10, 20 and 40 seconds. If the rejection persists, the
AWS error is reported; check the role trust policy and iam:PassRole
permissions. Other launch errors are not retried by this mechanism.

The application records an ECR image digest in the YAML and checks
it against the configured image tag (default `latest`) or digest
before launching a task. If they differ,
the command aborts unless force is supplied. Run plan and
register-task to refresh the recorded image baseline when needed.
This check does not pin a mutable image tag to a digest. Images in
other registries, such as Docker Hub, are not checked.

### state

    state [config-file]

Shows the configuration file that is used by commands without
`--config`, and the profile, DNS profile and region in it. Pass a
filename to select a different one. The .yml extension is optional.

### reset-history

    reset-history

Clear the saved configuration filename in .fargatestack/defaults.json. Does not
modify AWS resources or the stack YAML.

### status

    status service-name

Displays the status of a running service and its most recent event messages
in tabular form.

If you omit `service-name`, the command will attempt to determine the
target service by selecting the task of type `daemon`, `http`, or
`https`, but only if exactly one such service is defined in your
configuration file.

Use the `--max-events` option to control how many recent events are shown.
The default is 5.

### stop-task

    stop-task [task-arn|task-id|task-name]

Stops a running task. To get the task id, use the `list-tasks`
command.

You can use the task name if only one copy started by `run-task` is
running. If more than one is running, the command lists their ids and
does not stop any of them. If you omit the argument, the command uses
the task of type `task`, but only if exactly one is defined in your
configuration file.

### stop-service

    stop-service service-name

Stops a running service by setting its desire count to 0.

If you omit `service-name`, the command will attempt to determine the
target service by selecting the task of type `daemon`, `http`, or
`https`, but only if exactly one such service is defined in your
configuration file.

### start-service

    start-service service-name [count]

Start a service. `count` is the desired count of tasks. The default
is the configured desired\_count or 1.

If you omit `service-name`, the command will attempt to determine the
target service by selecting the task of type `daemon`, `http`, or
`https`, but only if exactly one such service is defined in your
configuration file.

### tasks

Displays a table that summarizes your stack resources.

### update-policy

    update-policy

Deprecated. This command displays a message and exits with a nonzero
status without modifying the stack. Use `--no-cache` to rediscover
resources and reconcile policies through the normal plan and apply
workflow. Review the policy differences before applying changes:

    app-fargatestack --no-cache --log-level trace plan
    app-fargatestack --no-cache apply

### update-service

    update-service [service-name]

Update an existing service to use the latest registered ECS task
definition. This does not regenerate JSON or register a definition.
After changes to YAML, run plan and apply, then update-service.
Alternatively, after generating JSON with plan, explicitly register
a new revision with register-task and then update-service.

If the task definition revision has not changed, update-service does
not force a deployment. For a service using the same image tag, use
redeploy to request a fresh deployment.

### update-target

    update-target [task-name]

Update an existing scheduled EventBridge target to use the latest
active ECS task definition revision for its configured family. No
task definition JSON or registration is required. Other target settings
are preserved. The recorded task ARN is updated after success.
`--dry-run` previews the update without changing the target or saving
the ARN. Use plan and apply to reconcile changes to the schedule itself.

### version              

Outputs the current version of `App::FargateStack`.

## Notes on Deletion of Resources

- You will be prompted to confirm the operation before any task is
deleted.
- Individual delete commands remove only the selected workload, even if
it is the last task in the configuration. Shared resources remain until
`destroy`. IAM roles and policies are not rebuilt during deletion;
review them separately using `--no-cache plan` if appropriate.
- Task entries remain as configuration skeletons unless `--purge-config`
is specified. Stop the workload and disable its schedule, if applicable,
before deleting it.
- `App::FargateStack` does not delete ECR images associated with tasks.
- ACM certificates are retained by default. External or shared ALBs and
certificates still in use are retained. EFS filesystems, buckets and
queues are retained by default; see Bucket Retention and Deletion and
Queue Retention and Deletion and EFS retention and deletion.

# DEPLOYMENT WORKFLOW GUIDE

## How to Use This Matrix

Start by reviewing the stack configuration. Publish any changed images
before planning. Use the workflow appropriate to your change:

    Change                             Commands (in order)
    ---------------------------------  -----------------------------------------------
    New one-shot task                  plan, apply, run-task
    New daemon or HTTP/HTTPS service   plan, apply, deploy-service
    New scheduled task                 plan, apply
    Existing service, new image tag    plan, apply, update-service
    Existing service, same mutable tag redeploy
    Change service CPU, memory, env    plan, apply, update-service
    Change service secrets or EFS      plan, apply, update-service
    Add bucket or queue                plan, apply (update-service if definition changes)
    Change scheduled rule              plan, apply
    Force a new task revision          plan, register-task
    Point service at latest revision   update-service
    Stop/restart service               stop-service / start-service

## Notes on the Workflow

Plan generates task definition JSON from YAML and reports resource and
definition changes. Apply performs provisioning and registers new or
changed task definitions; it is not normally necessary to register
the same definition again.

Register-task uses previously generated JSON; it does not read edited
YAML to regenerate it. Explicit registration is useful to refresh
the recorded image baseline or create a new revision on demand.
Run-task and deploy-service compare the recorded image digest with
the configured ECR image and may require explicit registration
or a deliberate force override. Force only bypasses that check; it
does not pin or change the image.

For existing services, registration alone does not move the service
to the new revision. Use update-service. Redeploy only forces a new
deployment of the existing revision, and is appropriate for refreshing
a mutable image tag rather than applying other configuration changes.

Changes to shared resources or IAM permissions may not require a new
task definition; plan reports definition changes separately. AWS state
is not reconciled simply by editing the local YAML.

# CLOUDWATCH LOG GROUPS

Each stack uses a shared CloudWatch log group. By default it is named
/ecs/app-fargatestack/APP-NAME. The stream prefix is the application
name; ECS creates streams in the form APP-NAME/TASK-NAME/TASK-ID
using the container name from the task definition.

Configure the log group at stack level, not inside a task:

    app:
      name: my-stack
    log_group:
      name: /ecs/app-fargatestack/my-stack
      retention_days: 30
    tasks:
      worker:
        type: daemon
        image: my-worker

## Log Group Notes

A new log group defaults to 14 days of retention if not specified.
An existing group is reused. Set retention\_days explicitly to keep
the desired retention policy: omitting it (or providing zero) for an
existing group causes apply to remove the retention policy, storing
logs indefinitely. Omitting it on first creation does not request
indefinite retention.

Choose a retention period supported by CloudWatch. Changing the YAML
and running plan/apply reconciles retention for an existing group.
Be careful when sharing a log group: retention and stack teardown
can affect logs from other workloads.

Use the logs command to read or follow events for a task. See the
command reference for its options and time-range syntax.

# IAM PERMISSIONS

The credentials used to run the CLI, the ECS execution role, and the
ECS task role serve different purposes. Scheduled workloads also
have a shared EventBridge role. By default the framework creates the
roles and their inline policies; names are derived from app.name.

## Task Execution Role vs. Task Role

The execution role (role in YAML) is used by ECS to pull images,
write logs and retrieve configured secrets at container startup.
The current execution policy also includes EFS client permissions
when EFS is configured.

The task role (task\_role in YAML) is used by the application inside
the container. Its generated policy includes configured S3 and SQS
resources and permissions for the configured Secrets Manager ARNs.
Review the generated policies rather than assuming that permissions
have been verified for every resource and task.

For a scheduled task, events\_role is the role that EventBridge assumes
to launch the task and pass the ECS roles.

## Task Names

Task definition families and schedule rules are named after the task and
are shared by all stacks in the same account and region. Use distinct task
names in different stacks. Plan reports a name that is in use by another
stack and apply stops before creating resources, unless force is
supplied. A different family can be specified for a task definition.

## Single IAM Task Role

All tasks in a stack share the same task role and the same execution
role. This simplifies resource provisioning and suits closely related
workloads in a common trust boundary. However, a task that does not
need access to a configured bucket or queue can still receive the
same access as the task that does.

Separate stacks are appropriate when workloads should have independent
permissions. The shared roles do not provide least privilege for each individual
task.

## Policy Management

Plan reports differences in generated inline policies; apply can
replace the managed policies. Changes to the same
inline policies outside App::FargateStack may be overwritten. If no
task policy is required, plan reports removal of the obsolete inline
policy and apply deletes it. Other policies attached to the role are
not affected.

The check-permissions command is advisory. It probes selected read
permissions and optionally simulates PassRole for named roles; it
does not certify that the calling principal can provision or delete
every resource. Use a deployment identity with the permissions
required for your intended operations rather than granting broad
permissions to application tasks.

# SECURITY GROUPS

The framework creates or reuses a stack security group for task ENIs
(security\_groups.fargate). HTTP and HTTPS tasks receive traffic from
the ALB security group, not directly from an internet-facing client.
The current ALB-to-task ingress rule uses the default application
port (80); review ingress when using a non-default container port.

Use security\_groups.fargate.group\_name to customize the generated
name, or use a known group ID in an existing configuration. When
using cached IDs, ensure the group belongs to the selected VPC.
The ALB group is recorded under security\_groups.alb.

EFS requires NFS connectivity between the task and EFS mount targets.
You can opt in to managing that ingress rule as described below.

# FILESYSTEM SUPPORT

A task can mount one EFS filesystem, either an existing filesystem
specified by ID or a shared filesystem provisioned for the stack.
ECS volumes use encryption in transit. The framework does not create
directories inside a filesystem.

Example:

    tasks:
      website:
        type: daemon
        image: my-website
        efs:
          id: fs-0123456789abcdef0
          path: /
          mount_point: /mnt/website
          readonly: true
          authorize_ingress: true

## Field Descriptions

    id                 existing filesystem ID (omit to use stack EFS)
    path               directory on EFS (default: /)
    mount_point        mount path in container (default: /mnt)
    readonly           read-only container mount (default: false)
    authorize_ingress  opt in to managing NFS ingress (default: false)
    security_groups    optional list of EFS mount-target group IDs

## Additional Notes

Ensure that mount targets are reachable from the selected task subnets
and the relevant filesystem permissions permit the intended access.

With authorize\_ingress enabled, App::FargateStack discovers the EFS
mount-target security groups and adds a TCP 2049 ingress rule
referencing the stack's task security group. If security\_groups is
specified, only those groups are authorized and each must be attached
to a mount target of the filesystem. Authorization fails if no
mount-target security groups are found. This requires permission to
describe mount targets and network interfaces and to describe and
modify security groups. The
tracked ingress is revoked when removing the stack security group
during teardown. Without the opt-in, configure access yourself.

The readonly setting controls the container mount. The generated volume
uses encryption in transit but does not configure EFS access points or
IAM authorization, nor does it grant EFS client IAM permissions.
Access depends on network connectivity, the filesystem policy and POSIX
permissions. A filesystem that requires IAM-authorized clients is not
supported by this configuration.

The above example uses an external filesystem; destroy never deletes
such a filesystem.

## Stack-managed EFS

Specify one named filesystem at the root of the stack configuration.
Tasks with an efs section and no id mount this filesystem:

    efs:
      name: website-data
      retain: true
    tasks:
      website:
        type: daemon
        image: my-website
        efs:
          mount_point: /mnt/website
          readonly: true

The framework creates an encrypted Regional filesystem using General
Purpose performance and Bursting throughput, a dedicated tagged
security group and one mount target per Availability Zone represented
by the configured private and public task subnets (preferring private
subnets). Ingress from the stack task security group is authorized
automatically. For these managed mounts, the task-level authorize\_ingress
and security\_groups settings are unnecessary; use them only for
external filesystems specified by id.

The filesystem is identified by a deterministic creation token and
stack ownership tag. Apply waits for the filesystem and mount targets
to become available before workloads can start. It reuses matching
resources and creates missing mount targets. An existing target with
an unexpected security group is not modified. The resolved id and ARN
are recorded in the root efs section. Plan reports uncreated resources
and defers task definition files requiring a new filesystem ID.

Provisioning credentials need EFS DescribeFileSystems, CreateFileSystem,
DescribeMountTargets, CreateMountTarget and DescribeMountTargetSecurityGroups
permissions, plus tagging and the EC2 security group and subnet permissions.
Deletion additionally requires DeleteMountTarget, DeleteFileSystem and
DeleteSecurityGroup permissions.

## EFS retention and deletion

Retain defaults to true. Destroy retains the filesystem, mount targets
and EFS security group, while removing ingress from the departing task
security group. An individual workload teardown never deletes the
shared filesystem.

WARNING: efs.retain: false permits permanent deletion of the stack-owned
filesystem and ALL its contents, whether or not it is empty. Destroy
verifies ownership, removes mount targets, waits for their removal,
deletes the filesystem and then attempts to remove the dedicated
security group. External or unverified resources are not deleted.
Review the teardown report for any remaining resources.

# CONFIGURATION

The `App::FargateStack` framework defines your application stack
using a YAML configuration file. This file describes your
application's services, their resource needs, and how they should be
deployed. Then configuration is updated whenever your run `plan` or
`apply`.

## GETTING STARTED

The fastest way to get up and running with `App::FargateStack` is to
use the `create-stack` command to generate a configuration file,
inspect the deployment plan, and then apply it.

### Prerequisites

- **AWS credentials** - configure a profile or use an IAM role. The AWS CLI
is not required for provisioning or image publication.
- Perl >= 5.16.3

    _NOTE: If you use `app-fargatestack-docker` you only need
    **Docker**. You only need Perl and the required Perl modules if you
    install `App::FargateStack` from the CPAN repository._

    See [https://app-fargatestack.tbcdevelopmentgroup.com](https://app-fargatestack.tbcdevelopmentgroup.com) for more
    detailed installation instructions.

- **Docker** - required for building and pushing container images or
for using the `app-fargatestack-docker` implementation
- An appropriately configured **AWS account**

    You can check your current environment's suitability for building
    Fargate applications using ["check-permissions"](#check-permissions).

        app-fargatestack --profile my-profile check-permissions
        app-fargatestack-docker --region us-east-1 check-permissions

    Your profile should allow creation of the resources you wish to
    provision, including the ability to create IAM roles and policies. Grant only
    the permissions required for the intended deployment.

- A **Route53 Hosted Zone** if you are planning to deploy HTTP or HTTPS
services.

### Step 1: Create a Configuration Stub

First, generate a minimal YAML configuration file. The `create-stack`
command provides a shorthand syntax to do this. You only need to
provide an overall application name, a service type, a service name,
and the container image to use.

The command below creates `my-stack.yml` in the current directory.
No AWS credentials are required for this step. The optional
`--profile` records the profile for subsequent deployment.

    app-fargatestack --profile my-profile create-stack my-stack daemon:my-stack-daemon image:app-fargatestack-helloworld

This will produce a configuration stub that looks something like this:

    app:
      name: my-stack
    profile: my-profile
    tasks:
      my-stack-daemon:
        image: app-fargatestack-helloworld
        type: daemon

This file contains the key pieces of information you provided:
the **application name**, the **task name**, and the **image** to use.

### Step 2: Plan the Deployment (Dry Run)

Next, run the `plan` command. This is a crucial step that acts as a
dry run. The framework will:

- Read your minimal configuration file.
- Intelligently discover resources in your AWS account (like
your VPC and subnets).
- Determine what new resources need to be created (like IAM
roles, a security group, an ECS cluster and a CloudWatch log group).
- Report a full plan of action without making any actual changes.
- Update your configuration file with the discovered values and
sensible defaults.

    app-fargatestack -c my-stack.yml plan

After this command completes, your `my-stack.yml` file will be fully
populated with all the information needed to provision your stack.

### Step 3: Apply the Plan

Once you have reviewed the plan and are satisfied with the proposed
changes, run the `apply` command. This will execute the plan and
create all the necessary AWS resources.

    app-fargatestack -c my-stack.yml apply

### Step 4: Deploy and Start the Service

The `apply` command creates all the necessary **infrastructure**, but
it does not start your service. This separation allows you to manage
your infrastructure and your application's runtime state
independently.

To create the ECS service and start your container, use the
`deploy-service` command.

    app-fargatestack -c my-stack.yml deploy-service my-stack-daemon

By default, this will start one instance of your task. To check its
status, use the `status` command:

    app-fargatestack -c my-stack.yml status my-stack-daemon

And to stop the service, simply run:

    app-fargatestack -c my-stack.yml stop-service my-stack-daemon

To restart a stopped service, run:

    app-fargatestack -c my-stack.yml start-service my-stack-daemon

### Resource Configuration

A stack has one ECS cluster and shared roles; each task entry generates
its own ECS task definition containing a single container.

The cluster is tagged `CreatedBy=App::FargateStack:stack-name`. `apply`
adds the tag to the cluster of an existing stack too, unless you chose the
cluster's name. This uses `ecs:ListTagsForResource` and
`ecs:TagResource`. Without these permissions you will see a warning and
the stack is deployed without the tag.

    Resource                    Configuration level    Scope
    --------                    -------------------    -----
    SQS queue and optional DLQ  stack                  shared
    S3 bucket                   stack                  shared
    Log group                   stack                  shared
    ECS roles/security group    stack                  shared
    Environment variables       task                   container
    Secrets injection           task                   container*
    EFS mount                   task                   container*

\* The task definition is task-specific, but generated IAM permissions
and the task security group are shared. A read-only EFS mount does
not imply a read-only role policy. Separate task definitions cannot
communicate using localhost simply because they belong to one stack.

## VPC AND SUBNET DISCOVERY

If the configuration does not have a `vpc_id`, `plan` looks for a VPC that
can run every task and service in the stack:

- If there is one, it is used and saved in the configuration.
- If there is none, or more than one, `plan` stops. Use
["check-vpcs"](#check-vpcs) to see what each VPC can run, then set `vpc_id`.

A public subnet is enough for a one-shot task. If the stack has only one-shot
tasks, VPCs with private subnets are considered first, and VPCs that have
only public subnets are considered if there are no others.

A VPC with endpoints but no NAT gateway is considered only if all of the
images in the stack are in ECR. A VPC that reaches the internet some other
way, such as through a transit gateway, is not found. Set `vpc_id` and
`subnets` to use it.

Selection is not proof of network connectivity. The checker can report
potential egress via NAT or endpoints but does not validate all routes
or security group rules. For candidate VPCs without a detected NAT
gateway, it lists available VPC endpoints and warns that access to
other services may be unavailable. Plan still performs its own discovery.

## SUBNET SELECTION

Subnet requirements depend on the workload. One private subnet is
sufficient for a one-shot task, scheduled task or daemon. A new internal
ALB requires two private subnets in different Availability Zones; a new
internet-facing ALB requires two public subnets in distinct zones and
private task placement in at least one of those zones. Reusing an
existing ALB does not require a new pair of ALB subnets.

Automatic classification inspects the effective route table for each
subnet, including implicit associations with the VPC main route table,
and classifies active IPv4 default routes:

    public     default route via an internet gateway
    private    default route via a NAT gateway
    isolated   neither default route exists

This is a discovery heuristic, not a connectivity test. If you set
`vpc_id` to a VPC that has endpoints and no NAT gateway, list the intended
subnets under private.
A private selection without a detected NAT route produces a warning.
A VPC without an Internet Gateway can be selected explicitly.

Example (replace these IDs with your own):

    vpc_id: vpc-0123456789abcdef0
    subnets:
      private:
        - subnet-00000000000000001
        - subnet-00000000000000002
      public:
        - subnet-00000000000000003
        - subnet-00000000000000004

Configured subnet lists are authoritative, even with `--no-cache`.
Membership in the selected VPC is checked on initialization. Discovered
lists are saved in the YAML and become the selection on subsequent
invocations. Remove the `subnets` section to rediscover subnets.

### Task placement and Availability Zones

One-shot tasks use the first configured private subnet by default.
`run-task` accepts `--subnet-id` to select another configured subnet.
Selecting a public subnet explicitly enables public IP assignment.
A stack containing only one-shot tasks can be provisioned with public
subnets alone, but launching a task then requires explicit selection.

Scheduled tasks use the first configured private subnet; daemon
services use up to the first two private subnets. Neither falls back to
public subnets, and public IP assignment is disabled.

HTTP/HTTPS services require private task subnets. The framework selects
private subnets matching the ALB's Availability Zones. An
internet-facing ALB uses public subnets. Traffic to the task is through
the ALB, not the public IP of the task.

Tasks require network access to image registries and logging endpoints,
and any application dependencies. NAT or suitable private endpoints
may provide that access; ensure routes, endpoint policies, security
groups and DNS work in the selected subnets. In particular, a subnet
being public does not by itself provide a public IP to a task.

## REQUIRED SECTIONS

Start with an application name, a tasks mapping, and an image for
each named workload. Specify the type (task, daemon, http or https);
the task-definition generator defaults an omitted type to task, but
explicit types are recommended. An HTTP or HTTPS workload also needs
a stack-level domain.

    app:
      name: my-stack
    tasks:
      worker:
        type: task
        image: my-worker

A task with a schedule is a scheduled job. The stack may have multiple
tasks and daemon services, but at most one HTTP or HTTPS service.

## FULL SCHEMA OVERVIEW

The following is an outline of supported configuration inputs; it is
not a complete YAML file to copy and apply. Specify only sections
needed by your application. Detailed semantics are in the resource
and deployment sections of this manual.

    app:
      name:                 # required
    profile:
    region:
    vpc_id:
    domain:                 # required for HTTP/HTTPS
    subnets:
      private: []
      public: []
    log_group:
      name:
      retention_days:
    cluster:
      name:
    role:
      name:
      policy_name:
    task_role:
      name:
      policy_name:
    events_role:
      name:
      policy_name:
    security_groups:
      fargate:
        group_name:
        group_id:
      alb:
        group_name:
        group_id:
    route53:
      profile:
      zone_id:
    alb:
      arn:
      name:
      type:
      port:
      create:
      retain:
      redirect_80:
      waf:
        enabled:
        managed_rules: []
    certificate:
      arn:
      retain:
    efs:
      name:
      retain:
    bucket:
      name:
      readonly:
      paths: [] # listing only; omit for all objects
    queue:
      name:
      visibility_timeout:
      delay_seconds:
      receive_message_wait_time_seconds:
      message_retention_period:
      maximum_message_size:
      max_receive_count:
      permissions:
        profile:
        include: []
        exclude: []
    dlq:
      name:
      # same queue attributes and permissions, except max_receive_count
    tasks:
      worker:
        type:
        image:
        name:
        family:
        size:
        cpu:
        memory:
        command:
        environment: {}
        secrets: []
        efs:
          id:
          path:
          mount_point:
          readonly:
          authorize_ingress:
          security_groups: []
        schedule:
        event_bus_name:
        tags: {}            # scheduled task launch tags
        desired_count:
        port:
        container_port:
        health_check:
          enabled:
          path:
          port:
          matcher:
          interval_seconds:
          timeout_seconds:
          healthy_threshold_count:
          unhealthy_threshold_count:
        autoscaling:
          cpu:
          requests:
          min_capacity:
          max_capacity:
          scale_in_cooldown:
          scale_out_cooldown:
          scheduled:
            window:
              start_time:
              end_time:
              days:
              min_capacity:
              max_capacity:

### Managed State

During plan and apply the framework adds names, IDs and ARNs of
discovered or provisioned resources. Examples include account, id,
last\_updated, cluster.arn, role.arn, task\_role.arn, events\_role.arn,
log\_group.arn, queue.arn, queue.url, dlq.arn, task arn, image\_digest,
target\_group\_arn, listener rules, EFS ARN and WAF state.

These are managed state, not inputs required for a fresh deployment.
Do not copy resource IDs or state from another account or region.
Keep the YAML and generated task definition JSON distinct; edit
configuration inputs rather than the generated task definition.

# TASK SIZE

Use size to select a CPU and memory profile:

    Profile      CPU units    Memory (MiB)
    -------      ---------    ------------
    tiny              256              512
    small             512             1024
    medium           1024             2048
    large            2048             4096
    xlarge           4096             8192
    2xlarge          8192            16384

Default profiles:

    task (without schedule)    tiny
    scheduled task             medium
    daemon                     medium
    http/https                 medium

To change the profile, change size and run plan again.

To use other values, specify cpu and memory instead of size. CPU is
specified in CPU units (1024 units = 1 vCPU), memory in MiB. Use a
supported Fargate CPU/memory combination. If only one of them is
specified, the other is taken from the profile.

It is an error to specify a size together with a different cpu and
memory. Earlier versions saved cpu and memory in the YAML along with
size. Plan and apply remove them if they match the profile.
The generated task definition has a single container.

# ENVIRONMENT VARIABLES

## Basic Usage

Use the environment mapping inside the task definition. Values
should be quoted strings, including numbers and boolean-like values:

    tasks:
      worker:
        type: daemon
        image: my-worker
        command: /usr/local/bin/worker
        environment:
          ENVIRONMENT: prod
          LOG_LEVEL: info
          DEBUG_MODE: "0"

Values are passed literally to the container; shell substitutions
are not performed.

## Container Commands

`command` replaces the image's default command. It can have arguments,
and quotes work the way they do in a shell:

    command: /usr/local/bin/report.pl --days 7 --title "Daily Report"

You can also use a list, which is passed to the container exactly as it
is:

    command:
      - /usr/local/bin/report.pl
      - --days
      - 7
      - --title
      - Daily Report

No shell runs your command, so pipes, redirection and variables do not
work. If you need them, run a shell:

    command: [/bin/sh, -c, 'extract.pl | report.pl > /mnt/reports/daily.txt']

If the image has an `ENTRYPOINT`, the command is passed to it as
arguments. If that entrypoint is `sh -c`, which expects one argument, use a
list with one item.

## Security Note

Environment settings are written to generated JSON and sent to ECS.
Do not put passwords or tokens in the plaintext mapping. Use
existing Secrets Manager secrets instead.

## Injecting Secrets from Secrets Manager

Use a list of secret paths with environment variable names:

    tasks:
      worker:
        type: daemon
        image: my-worker
        secrets:
          - /my-stack/mysql-password:DB_PASSWORD

The framework looks up the secret's ARN and generates an ECS secrets
entry containing the name and ARN, not the plaintext value. If an
environment name is omitted, it derives an uppercase name from the
last component of the secret path. Prefer specifying the name
explicitly. Existing secret values are not provisioned or rotated
by the framework.

The container agent retrieves the secret at task startup using the
execution role. The generated task policy also grants access to
resolved secret ARNs for programmatic retrieval. Both shared IAM
policies include the distinct secret ARNs resolved across all tasks
in the stack. Each task definition contains only its configured
secret environment variables. Use separate stacks when workloads
require independent secret permissions.

## Environment Variable Best Practices

Use descriptive environment variable names. Never log secret values.
Ensure task network access to Secrets Manager and review IAM and
KMS permissions for your secrets. New tasks are needed to pick up
changes to injected secret values; this is not a live configuration
update inside an already running container.

# SQS QUEUES

The framework supports one stack-level SQS queue and an optional
dead-letter queue (DLQ). Both are shared by the stack's task role.

## Basic Queue Configuration

    queue:
      name: my-worker-queue

Include max\_receive\_count to request a DLQ when creating the main
queue. The default DLQ name is the main queue name followed by -dlq.
The optional dlq mapping can override its name and attributes.

    queue:
      name: my-worker-queue
      max_receive_count: 5
    dlq:
      name: my-worker-dlq

## Customizing IAM Permissions

Each queue may have a permissions mapping with profile, include and
exclude. The selected profile defines the initial allowed actions;
include adds actions and exclude removes actions from that list
(not an explicit IAM Deny).

    Profile    Allowed actions
    -------    ---------------
    consumer   ReceiveMessage, DeleteMessage, ChangeMessageVisibility
    producer   SendMessage, GetQueueAttributes
    admin      sqs:*
    none       no base actions; specify needed actions in include

Both queues default to consumer if no profile is specified. Actions
are granted on the configured queue ARN. Include or exclude uses
full IAM action names with the sqs: prefix.

### Example

    queue:
      name: my-worker-queue
      max_receive_count: 5
      permissions:
        profile: consumer
        include:
          - sqs:GetQueueAttributes
    dlq:
      name: my-worker-dlq
      permissions:
        profile: producer

Choose permissions appropriate to the application's actual use of
the queue and DLQ. With the none profile, specify at least one action
if you require a generated policy; check the resulting statement.

## Default Queue Attributes

For new queues, App::FargateStack uses these defaults unless
overridden in the relevant queue or dlq mapping:

    visibility_timeout: 30
    delay_seconds: 0
    receive_message_wait_time_seconds: 0
    message_retention_period: 345600
    maximum_message_size: 262144

Time values are in seconds and message size is in bytes.
The max\_receive\_count key is optional; if present but zero/empty,
the default is 5. Do not include that key unless a DLQ is desired.
Creation defaults are not written back as configured attributes.

## Queue Attribute and DLQ Reconciliation

Plan and apply inspect live queue attributes, including when cached
queue identifiers are available. Plan reports the current and desired
values for explicitly configured attributes that differ. Existing
queues are updated only with --force; creating a new queue does not
require force. Unspecified attributes retain their live values.

For older configurations, the framework previously recorded creation
defaults in YAML. These existing keys are treated as configured values.
Remove any attributes you do not want the framework to manage.

For example, to attach a DLQ to an existing main queue:

    queue:
      name: my-worker-queue
      max_receive_count: 5

After reviewing plan, run apply --force. The framework creates a
missing DLQ before attaching its redrive policy to the main queue.
It can also update explicitly configured DLQ attributes or retry
counts. The comparison ignores differences in JSON key order and
numeric string representation. Plans use the anticipated ARN for a
queue not yet created; apply discovers the actual ARN.

Removing max\_receive\_count stops managing the DLQ and its redrive
policy; the framework does not detach the policy or delete queues.
A remaining dlq mapping is inactive for provisioning and generated
DLQ IAM permissions. Changing the DLQ target does not delete the old
queue.

Reducing message retention can expire existing messages. Review the
proposed changes and use credentials authorized for GetQueueAttributes
and SetQueueAttributes before applying them. Changes to several queues
are not atomic; rerun plan if an update fails partway through.

## Queue Retention and Deletion

Queues, including the DLQ, are retained by default. To request deletion
during full stack teardown:

    queue:
      name: my-worker-queue
      max_receive_count: 3
      retain: false

New queues receive a CreatedBy=App::FargateStack:stack-name tag in the
create request. Existing queues are never tagged or adopted. Untagged
or externally owned queues are retained, even with --force.

The main queue and its configured DLQ share a retention policy; do
not specify dlq.retain. Both must be owned by the stack, have no
messages and have no other source queues. An unexpected redrive target
or incomplete verification prevents deletion of either queue. Individual
workload teardown never deletes queues.

Stop all producers, including producers outside the stack, before
destroying queues. Actual teardown checks visible, delayed and in-flight
message counts four times over three minutes. The dry run checks once
and reports a conditional deletion. SQS counts are approximate and
the checks cannot prevent concurrent sends or configuration changes.
No messages are purged, and --force does not bypass these checks.

The main queue is deleted first. If deleting the DLQ subsequently
fails, rerun destroy after resolving the error. Review the teardown
summary for retained resources. The provisioning credentials need
sqs:TagQueue in addition to sqs:CreateQueue for new queues, and
sqs:ListQueueTags, sqs:ListDeadLetterSourceQueues, sqs:GetQueueAttributes,
sqs:GetQueueUrl and sqs:DeleteQueue for optional deletion.

## IAM Policy Updates for Queues

Generated task-role permissions for configured queue ARNs are
reconciled during apply. Review the proposed policy with plan and
ensure it grants the actions required by your worker.

# SCHEDULED TASKS

The Fargate stack framework allows you to schedule container-based jobs
using AWS EventBridge. This is useful for recurring tasks like report generation,
batch processing, database maintenance, and other periodic workflows.

A scheduled task is defined like any other task, using `type: task`, and
adding a `schedule:` key containing an EventBridge cron or rate
expression.

## Scheduling a Task

To schedule a task, add a `schedule:` key to your task definition. The
value must be a valid AWS cron or rate expression, such as:

    cron(0 2 * * ? *)   # every day at 2:00 AM UTC
    rate(15 minutes)    # every 15 minutes

Example:

    tasks:
      daily-report:
        type: task
        image: report-runner:latest
        schedule: cron(0 2 * * ? *)

_Note: All cron expressions are interpreted in UTC._

The framework will automatically create an EventBridge rule tied to
the task definition. When triggered, it will launch a one-off Fargate
task based on the configuration. The EventBridge rule is named using
the pattern "&lt;task>-schedule".

All scheduled tasks support environment variables, secrets, and other
standard task features. A rate expression (such as rate(1 day)) is
also accepted. The optional tags mapping supplies tags for scheduled
task launches. The rule is enabled when created or replaced by apply.

Disable the schedule with disable-scheduled-task and enable it with
enable-scheduled-task. Use show cloudtrail-events to diagnose failed
launches, including missing PassRole authorization when no task or
container logs are produced. See the command reference for syntax.

## Running an Adhoc Task

You can run a scheduled (or unscheduled) task manually at any time using:

    app-fargatestack run-task task-name

By default, this will:

- Launch the task using the defined image and configuration
- Wait for the task to complete (unless `--no-wait` is passed)
- Retrieve and print the logs from CloudWatch when the task exits

This is ideal for debugging, re-running failed jobs, or triggering
occasional maintenance tasks on demand.

## Services vs Tasks

A task of type `daemon` is launched as a long-running ECS service
and ECS attempts to maintain the configured desired task count.

A task of type `task` is run using `run-task` and may run once,
forever, or periodically - but it will not be automatically restarted
if it fails.

# S3 BUCKETS

The framework creates or reuses one stack-level bucket. Its access
policy is generated as part of the shared ECS task role. Bucket
policies are not created or modified; the obsolete bucket.policy
option is no longer supported.

## Basic Bucket Configuration

    bucket:
      name: my-app-bucket

This specifies a bucket to provision or reuse. When paths is omitted,
the generated task policy grants read/write object access to all keys
in the named bucket. To specify the same scope explicitly:

    bucket:
      name: my-app-bucket
      paths:
        - "*"

The generated policy allows GetObject and PutObject on matching
object ARNs and ListBucket on the bucket. It does not grant
DeleteObject. Quote the wildcard in YAML.

## Restricted Bucket Access

    bucket:
      name: my-app-bucket
      readonly: true
      paths:
        - public/*
        - logs/*

With readonly enabled, the generated object permissions include
GetObject but not PutObject. Each path is appended literally to
the bucket ARN to construct an IAM object resource pattern. Include
the wildcard as appropriate. With paths omitted, object access defaults
to the whole bucket. An explicit empty list (paths: \[\]) grants bucket
listing only. A null value or a non-list paths value is invalid.

Existing stacks that omitted paths previously received no effective
object access. Review the proposed IAM policy with plan when upgrading;
specify paths: \[\] to preserve list-only access.

ListBucket is granted on the bucket itself and is not restricted by
the paths list. The paths option restricts object operations, not
the set of keys that can be listed.

## IAM Based Bucket Access Enforcement

The framework relies on generated role permissions and does not
maintain a bucket policy. Review the policy for scope and any
additional actions your application needs.

## Using Existing Buckets

Existing bucket policies, KMS requirements and other AWS permissions
can affect access. An explicit deny can override an allow in the
task-role policy. Verify access using the role and resource the
application actually uses.

## Bucket Retention and Deletion

Buckets are retained by default. To request deletion of an empty,
stack-owned bucket during full teardown:

    bucket:
      name: my-app-bucket
      retain: false

New buckets receive a CreatedBy=App::FargateStack:stack-name tag
in the create request. Existing buckets are reused without adding
or changing their tags. Buckets created by older releases without
an ownership tag are retained.

The account owner must match the stack's AWS account and the live
ownership tag must match the stack name. A bounded version listing
checks for current objects, historical versions and delete markers.
A nonempty bucket or incomplete verification prevents deletion,
even with --force. S3 also rejects deletion if objects or versions
appear after the emptiness check.

The framework never empties a bucket or deletes object versions or
delete markers. Individual workload teardown always retains the
stack bucket. Use --dryrun destroy to review proposed deletions.

Stop any external writers and avoid concurrent resource creation,
tag changes or deletion during teardown. The ownership check and
deletion are separate requests. In us-east-1, S3 has legacy behavior
when a create request names an existing bucket; do not concurrently
provision the same bucket name.

Provisioning credentials require s3:CreateBucket and s3:TagResource
to create a tagged bucket. Optional deletion requires
s3:GetBucketTagging, s3:ListBucketVersions and s3:DeleteBucket.
These are provisioning permissions, not application task-role
permissions. The generated application access policy is unchanged.

# HTTP SERVICES

## Overview

Set a task's type to `http` or `https` to provision an ECS service behind
an Application Load Balancer (ALB). A stack can expose one such service.
Other daemon and one-off tasks can coexist in the same stack.

The task type determines the default listener protocol, ALB scheme and
Route 53 hosted zone. TLS terminates at the ALB; the backend
container receives HTTP traffic.

## Behavior by Task Type

    Type     ALB              Listener             Route 53 zone
    http     internal         HTTP 80              private
    https    internet-facing  HTTPS 443            public
                              HTTP 80 redirect

A service needs a domain and a hosted zone matching `alb.type`.
Private zones must be associated with the VPC from which clients resolve
the name. New ACM public certificates require public DNS validation even
for a private HTTPS service.

The Fargate service runs in private subnets. A new internet-facing ALB
uses public subnets; a new internal ALB uses private subnets. Provide
suitable subnets in different Availability Zones for the ALB. The
framework selects private task subnets in the ALB's Availability Zones.

The `alb.type` field controls ALB creation, discovery and hosted-zone
selection independently of the listener protocol. Set it to `private`
for a private HTTPS service or `public` for a public HTTP service.
An explicitly supplied ALB must match this setting. Public HTTP produces
a warning because traffic is unencrypted.

## Architecture

    Client
      |
      | domain resolved through Route 53
      v
    Application Load Balancer
      | host-header listener rule
      v
    Target group (HTTP)
      |
      v
    ECS service (Fargate tasks in private subnets)

## Example Minimal Configuration

    app:
      name: http-test
    domain: http-test.example.com
    tasks:
      http-test:
        type: http
        image: http-test:latest

For HTTPS, change the task type to `https` and use a domain in a public
hosted zone.

VPC, subnet, ALB and hosted-zone discovery can reduce the amount of
configuration required. If discovery is ambiguous or unsuitable, specify
the resource explicitly. In particular, use `vpc_id` to identify the
VPC and `route53.zone_id` to select the hosted zone. Use
`route53.profile` when the hosted zone is managed in another account;
that profile must have the permissions needed to manage its records.

    app-fargatestack -c http-test.yml plan
    app-fargatestack -c http-test.yml apply
    app-fargatestack -c http-test.yml deploy-service http-test

Review the plan before applying it. Applying the stack provisions the
infrastructure and registers the task definition; deploy the ECS
service separately. Stop the service before destroying its resources.

Plan reports an error if the domain already has an address record or a
CNAME that does not point to the stack's ALB, and apply stops before
creating anything. Use `--force` to replace an existing A record. The
previous value is not saved. A CNAME must be removed first.

An ALB may respond with HTTP 503 until its targets become healthy.
Allow time for DNS changes and health checks. If the public name
resolves outside the VPC but not inside it, check for a private
hosted zone that shadows the public domain. Also check private hosted
zone associations when internal names fail to resolve.

## Application Load Balancer

You can supply an existing ALB ARN:

    alb:
      arn: arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/app/example/0123456789abcdef

When no ARN is supplied, the framework searches for a compatible ALB.
If several candidates exist, select one explicitly or request a new ALB
with `--create-alb` (or `alb.create: true`). The creation option bypasses
discovery, not an explicitly configured ARN.

Reusing an ALB can reduce costs but changes shared infrastructure:
listener rules, security groups, certificates and WAF associations may
affect other applications. Ensure the ALB is suitable for the stack's VPC,
subnets, scheme and listener ports. A dedicated ALB is preferable when
isolation is required.

ALBs created by the stack are tagged `CreatedBy=App::FargateStack:stack-name`.
To retain an owned ALB after teardown, set `alb.retain: true`. External
or shared ALBs are retained regardless of this setting. The framework
removes the current application's listener rules and target group where
safe; attached security groups and certificates required by a retained
ALB remain available. See the resource deletion notes.

### Port and Listener Rules

The `alb.port` option controls the main listener port. HTTPS also
creates a port 80 redirect to the HTTPS listener by default. Set
`alb.redirect_80: false` to omit that redirect when provisioning.

The task `container_port` setting defaults to 80 and is independent
of the ALB listener port. It controls both ECS port mappings, the target
group port, and ALB-to-task security group ingress. The legacy `port`
and `host_port` settings are accepted but must agree if specified.
The configuration is saved with `container_port` only.
An explicit health check port also receives ALB-to-task ingress.
Existing target groups are not recreated when the port changes.

### Target Health Checks

The framework creates an HTTP target group. By default, health checks
use the container port, path `/` and HTTP status `200`. To customize
checks at target-group creation, configure the task's `health_check`
block with `enabled: true`.

    tasks:
      http-test:
        type: http
        image: http-test:latest
        health_check:
          enabled: true
          path: /health
          port: 80
          matcher: "200"
          interval_seconds: 30
          timeout_seconds: 5
          healthy_threshold_count: 5
          unhealthy_threshold_count: 2

An existing target group is reused; do not assume changing the health
check configuration will update it in place.

## ACM Certificate Management

For HTTPS, the framework uses an existing certificate or requests one
in the ALB's region. Supply `certificate.arn` to choose a certificate;
legacy task-level and top-level `certificate_arn` settings remain
supported, in that order of precedence after `certificate.arn`.

When no ARN is specified, discovery looks for the configured domain.
Specify the ARN when discovery cannot identify a unique suitable
certificate, or when using a certificate that covers the domain via
a wildcard.

New certificates use DNS validation. The ARN is saved before waiting
for issuance, and the framework attempts to create the required DNS
validation record. For a private HTTPS service, the application alias
remains in the private hosted zone; the validation CNAME is written to a
separately discovered public zone. Set `route53.validation_zone_id`
to select the public zone explicitly. An already issued certificate does
not need a validation DNS write. If validation does not complete in the polling
window, correct any DNS or permission problems and run `apply` again
to resume the request. An issued certificate is required for HTTPS.

Certificates are retained by default. To request deletion of an unused
certificate created by this stack, configure:

    certificate:
      retain: false

External, unverified or in-use certificates are retained even when
retention is disabled. Newly requested certificates have the same
stack ownership tag as ALBs. A tag identifying only the provisioning
tool does not establish stack ownership.

## AWS WAF Support

AWS WAF can protect an ALB using AWS-managed rule groups. A web ACL
applies to the entire ALB, not just one hostname or listener rule.
Take particular care when reusing a shared ALB.

### Enabling WAF Protection

    alb:
      waf:
        enabled: true
        managed_rules: [linux-app, admin]

If `managed_rules` is omitted, the `default` bundle is used. You
can also specify `alb.waf.name` to select a regional web ACL by name.
The framework creates the ACL if necessary and associates it with
the ALB. The `create-stack` WAF shorthand is available for HTTPS.

Setting `enabled: false` skips WAF provisioning; it is not a request
to disassociate or delete an existing ACL. Web ACLs are retained during
stack teardown and may require separate administrative cleanup.

### Configuring Managed Rules

The YAML list is the source of truth for the managed rule list.
Use individual keywords or bundles. Avoid overlapping bundles that
select the same rule group more than once.

#### Rule Set Keywords

- `base`: common rules, Amazon IP reputation and known bad inputs.
- `admin`: administrative page protection.
- `sql`: SQL injection protection.
- `linux`: Linux and Unix rule groups.
- `php`, `wordpress`, `windows`: platform-specific rules.
- `anonymous`: anonymous IP list; may block legitimate users.
- `ddos`: application-layer DDoS rule group.
- `premium`: account creation fraud, account takeover and bot control; additional charges apply.

#### Rule Bundles

- `default`: base and sql.
- `linux-app`: default and linux.
- `wordpress-app`: default, linux and wordpress.
- `windows-app`: default and windows.
- `all`: base, linux, wordpress, php, windows, sql and admin. May exceed the WAF capacity quota.

To exclude a rule group, prefix its full AWS rule-group name with a
minus sign. Exclusions are applied after expanding the bundles.

    alb:
      waf:
        enabled: true
        managed_rules: [linux-app, "-AWSManagedRulesUnixRuleSet"]

### The Bootstrap Process (First Run)

Review the desired rules with `plan`, then run `apply` to create
or update the ACL and associate it with the ALB. The framework saves
the retrieved AWS ACL in `web-acl.json` and records its ARN, ID,
rule checksum and lock token in the configuration.

### Ongoing Management (Subsequent Runs)

Edit `alb.waf.managed_rules` in the YAML file and run `plan` and
`apply` again. The generated `web-acl.json` is a snapshot for
inspection, not an input file. Manual edits to it are not applied.

### Conflict and Drift Management

If the live rule list already matches the desired rules, no rule
update is required. Otherwise, the framework checks the saved
version-2 rule checksum and lock token. If they match AWS, the YAML
change can be applied normally.

If the baseline is missing, unverified or differs from AWS,
`plan` reports the conflict and `apply` refuses to overwrite the
rule list unless `--force` is specified. Review the existing ACL
and the proposed differences before using force; rules added outside
the framework may be lost. A legacy checksum alone is not a verified
baseline. If an update has not propagated, run `plan` again before
retrying.

### Estimated Cost

WAF incurs charges for web ACLs, rules and requests. Some managed
rule groups, including premium features, incur additional charges.
Check https://aws.amazon.com/waf/pricing/ before provisioning.

## Roadmap for HTTP Services

Path-based routing on ALB listeners is not currently implemented.

# AUTOSCALING

## Overview

AWS Application Auto Scaling can adjust the desired count of an ECS
service through target tracking, scheduled actions or both. Autoscaling
is supported for HTTP, HTTPS and daemon services, not one-off or
scheduled standalone tasks. Daemons support CPU and scheduled scaling,
not ALB request-based scaling.

Autoscaling requires a deployed service. During `plan` and `apply`,
autoscaling for undeployed services is deferred. `deploy-service`
configures it after service creation; subsequent `apply` runs
reconcile the deployed services.

## Enabling Autoscaling

Add an `autoscaling` block to the task configuration. Choose a CPU
or ALB request target, a schedule, or a metric together with a schedule.

## Configuration Parameters

- `cpu`: target average CPU utilization percentage (use a positive value up to 100).
- `requests`: target ALB requests per target per minute, for HTTP/HTTPS services.
- `min_capacity`: minimum task count for metric scaling (default 1).
- `max_capacity`: maximum task count for metric scaling (default 2).
- `scale_in_cooldown`: scale-in cooldown in seconds (default 300).
- `scale_out_cooldown`: scale-out cooldown in seconds (default 60).
- `scheduled`: named capacity schedules, described below.

Choose only one metric. Use positive metric targets and sensible
nonnegative capacity bounds, with minimum no greater than maximum.
Policy names and ARNs recorded by the framework are managed state.

## Example: Scaling on CPU Utilization

    tasks:
      worker:
        type: daemon
        image: my-worker:latest
        autoscaling:
          min_capacity: 1
          max_capacity: 5
          cpu: 60

## Example: Scaling on ALB Requests

    app:
      name: my-website
    domain: my-website.example.com
    tasks:
      my-website:
        type: https
        image: my-website:latest
        autoscaling:
          min_capacity: 2
          max_capacity: 20
          requests: 1000
          scale_in_cooldown: 600
          scale_out_cooldown: 120

## Scheduled Scaling Configuration

Each entry under `scheduled` generates two recurring AWS scheduled
actions, one at the start of the window and one at the end.

- `start_time` and `end_time`: required, in **MM:HH UTC** (minute first, then hour, matching AWS cron field order). Quote these values.
- `days`: required, a single day or non-wrapping inclusive range, such as MON-FRI or 2-6 (SUN=1, SAT=7).
- `min_capacity` and `max_capacity`: required pairs in start/end order, such as 2/1 and 4/2.

Both actions use the same day range. Specify a same-day window; do not
assume an overnight window automatically advances the end day.

For schedule-only scaling, minimum and maximum must equal each other
at each boundary. Initial capacity is the service's desired count
until a scheduled action runs.

    tasks:
      worker:
        type: daemon
        image: my-worker:latest
        desired_count: 1
        autoscaling:
          scheduled:
            business_hours:
              start_time: "00:09"
              end_time: "00:18"
              days: MON-FRI
              min_capacity: "3/1"
              max_capacity: "3/1"

This sets the desired count to three at 09:00 UTC and one at 18:00 UTC
on weekdays.

## Example: Combined Metric and Scheduled Scaling

When metric scaling is also enabled, the scheduled actions change the
minimum and maximum bounds within which target tracking operates.
The scheduled maximum must not exceed the top-level maximum.

    tasks:
      worker:
        type: daemon
        image: my-worker:latest
        autoscaling:
          min_capacity: 1
          max_capacity: 10
          cpu: 75
          scheduled:
            business_hours:
              start_time: "00:09"
              end_time: "00:18"
              days: MON-FRI
              min_capacity: "2/1"
              max_capacity: "10/2"

The service tracks CPU continuously, with capacity bounds of 2 to 10
during the weekday window and 1 to 2 after the end action runs.

## Drift Detection and Management

Review changes with `plan` before applying them. Existing metric
policy changes require `--force`. Without schedules, changes to
registered capacity bounds also require force. When a schedule is
configured, the framework preserves live capacity bounds rather than
resetting them to the metric configuration on every apply.

Scheduled actions are created or updated when their schedule or
capacity settings differ. Removing an entry from YAML does not
automatically delete the existing AWS scheduled action or metric
policy. Use the separate `delete-scheduled-action` and
`delete-scaling-policy` commands when retiring them.

### The `autoscaling` keyword

The `create-stack` command supports the `autoscaling:cpu` and
`autoscaling:requests` shorthand for compatible services. Append
a target value to override the defaults:

    autoscaling:cpu=60
    autoscaling:requests=500

Omitting the value uses 60 for CPU or 500 for requests. The generator
also supplies the metric capacity and cooldown defaults listed above.
Review and customize the resulting YAML before provisioning.

# CURRENT LIMITATIONS

App::FargateStack is intended for small, closely related applications
and tasks, rather than as a general-purpose orchestration framework.

- A stack may contain multiple standalone tasks, scheduled tasks and daemon services, but only one HTTP/HTTPS service.
- Each task definition contains one container. Separate tasks do not share a network namespace or communicate over localhost.
- Each task supports one EFS filesystem and mount configuration.
- Generated task definitions use Fargate's default Linux/x86-64 runtime; other operating systems and CPU architectures are not configurable.
- All workloads in a stack share the ECS execution role and task role. Separate stacks are appropriate for workloads requiring independent permissions.
- Load balancer routing, WAF rules, health checks and autoscaling expose a limited set of configuration options. Not all settings on reused AWS resources are reconciled in place.
- Out-of-band changes may require manual reconciliation. The tool is not a continuous infrastructure controller.

# TROUBLESHOOTING

## Check the environment first

Check the effective AWS profile, region and stack configuration before
diagnosing a deployment. The current stack, shown by `state`, may
not be the one that you expect.

    app-fargatestack --profile sandbox --region us-east-1 check-permissions

This independent, read-only check helps identify missing permissions
and networking prerequisites. A PASS result is not a guarantee that a
particular workload will run: routes, security groups, endpoint
policies and the actual ECS roles must still be correct.

Use `--log-level debug` for more detail. Trace output may contain
sensitive data; do not publish unredacted logs.

## Warning: task placed in a public subnet

A public subnet provides a route to an Internet Gateway, not
automatically a public IP for every task. Prefer private task subnets,
with a public ALB for an internet-facing HTTPS service.

For a one-shot task, `run-task` normally selects the first private
subnet. An explicitly selected public subnet enables public IP
assignment and logs a warning or error-level diagnostic:

    app-fargatestack -c job.yml --subnet-id subnet-0123456789abcdef0 run-task worker

Use this only when you intend to assign a public IP to the task.
Keep its security group appropriately restricted.

There is no automatic public-subnet fallback. Scheduled tasks, daemon
services and HTTP/HTTPS services require private task subnets. Configure
NAT, suitable VPC endpoints or other private connectivity to reach
required services.

## Why does my task fail with a "ResourceInitializationError" message?

A task can fail before the container starts. For example:

    ResourceInitializationError: unable to pull secrets or registry auth:
    The task cannot pull registry auth from Amazon ECR:
    ... dial tcp ...:443: i/o timeout

Check the actual subnet and security group used by the task, including:

- Routes and NAT access, or ECR API and ECR Docker interface endpoints and an S3 gateway endpoint for private ECR image pulls.
- Connectivity to CloudWatch Logs, Secrets Manager and other required services. For external registries or internet APIs, private AWS endpoints alone may not suffice.
- Endpoint DNS, endpoint policies and security group rules.
- The ECS execution role's permissions to pull the image, write logs and retrieve startup secrets. Application permissions belong to the task role.
- The image reference and availability of the image for the generated task's runtime architecture.
- EFS mount targets, TCP 2049 ingress from the task security group and the configured EFS path.

Planning discovers subnets and related resources, but does not verify
end-to-end task connectivity. Use the permission checker as a starting
point, not as proof that the workload can start.

## My task failed to start and the reason is unclear

If a service is not reaching its desired count, inspect its ECS events
and then list recently stopped tasks:

    app-fargatestack -c web.yml status website
    app-fargatestack -c web.yml list-tasks stopped

The stopped-task table includes a Stopped Reason column. For example:

    ResourceInitializationError: failed to invoke EFS utils
    commands... mount.nfs4: mounting failed, reason given by server:
    No such file or directory

This is a useful starting point for investigating the EFS path.
An empty application log may simply mean the container never started.

For a one-shot job, run with the default waiting behavior to see the
task state, stopped reason and container exit code:

    app-fargatestack -c job.yml run-task worker

A wait timeout does not stop the task. A failure before the container
starts may have no exit code or CloudWatch log stream.

To review application logs without following the stream:

    app-fargatestack -c web.yml --no-log-wait logs website 15m

## My scheduled task never starts

If a scheduled task produces neither logs nor stopped tasks, the
EventBridge invocation itself may have failed before ECS accepted it.

    app-fargatestack -c nightly.yml show cloudtrail-events report 15m

For example, a CloudTrail entry may show:

    Error Code     Error Message
    AccessDenied   ... not authorized to perform iam:PassRole ...

Check the EventBridge role's permission to run the task and pass its
execution and task roles. CloudTrail events may take time to appear.
The command requires a stack still configured with a scheduled task;
run it before removing the schedule or destroying the stack.

CloudTrail helps diagnose failed RunTask API calls. When a launch
succeeds but the task stops during initialization, ECS stopped reasons
and service events are the more relevant diagnostic.

## My HTTP/HTTPS service is not reachable

Start with service status and logs. An ALB can return HTTP 503 while
no healthy targets are registered. Check the container port, security
groups and target-group health check path and response.

If DNS lookup fails, check the selected Route 53 hosted zone and the
VPC association for a private zone. A private zone can shadow a
public zone for the same domain within a VPC. Compare resolution
inside and outside the VPC where appropriate.

For HTTPS, also verify that the certificate is issued, the correct
listener is configured and the certificate covers the requested name.
See the HTTP SERVICES section for the provisioning workflow.

## Why is my task or service still using an old image?

Distinguish three things: the image reference in the generated ECS
task definition, the ECR digest recorded in the YAML, and the digest
actually running in an ECS container.

The framework normally registers a tagged ECR image reference, not
a digest-pinned reference. The recorded digest is bookkeeping used
by the image-alignment check, not a guarantee of the image ECS pulls.
The check resolves the configured ECR tag (default `latest`) or
digest, rather than assuming all tasks use the latest tag.

If `run-task` or `deploy-service` reports that the recorded image
does not match the configured ECR image, review the discrepancy before
using `--force`. For an updated image under the same tag,
refresh the baseline by registering a task definition:

    app-fargatestack -c job.yml plan
    app-fargatestack -c job.yml register-task worker
    app-fargatestack -c job.yml run-task worker

The registration command reads the generated JSON and records the
current ECR digest. It does not change an existing running service.

For a changed task configuration or image reference, modify the YAML,
review the plan and apply the changes:

    app-fargatestack -c web.yml plan
    app-fargatestack -c web.yml apply
    app-fargatestack -c web.yml update-service website

The update command points an existing service at the latest registered
task definition. If the revision is unchanged and the service references
a mutable tag whose image has been republished, request a fresh
deployment:

    app-fargatestack -c web.yml redeploy website

Redeploy uses the service's current revision; it cannot change a
digest-pinned image reference. The service status table shows the task
definition revision and running image digest where available.

For scheduled tasks, ensure the EventBridge target points to the
intended registered revision. Registering a task also updates its
existing scheduled target. Review the appropriate deployment workflow
before making changes.

Use versioned images where practical.

# ROADMAP

Possible future enhancements include:

- Multiple HTTP/HTTPS services in a stack.
- Path-based routing on ALB listeners.
- Multiple containers within a task definition, allowing closely related containers to communicate over localhost.
- Lightweight service discovery for related services in separate tasks.

These are directions for investigation, not promised functionality
or release dates.

# FAQ

## Can I configure multiple tasks and daemons in the same cluster using a single configuration file?

Yes. A stack may contain one-shot tasks, scheduled tasks, daemon
services and one HTTP/HTTPS service. Each entry in `tasks` generates
its own task definition with one container.

EFS mounts and injected secrets are configured per task. S3 buckets
and SQS queues are configured at stack level. Tasks share the stack's
execution and application IAM roles, so define separate stacks if
their permissions need to be isolated.

Sharing a stack does not imply that containers share localhost.
Multi-container task definitions and automatic service discovery
are not currently implemented.

## Do I need to know (or install) Perl to use this?

No. The CLI image bundles Perl and its dependencies. Users who do
not want to install Perl can use the Docker image
`rlauer/app-fargatestack:latest`; installing the distribution directly
is also supported.

The Docker launcher `app-fargatestack-docker` uses the published
image by default. It can also be installed as a standalone Bash
executable without Perl. Set `AFS_IMAGE` to select another image.

    app-fargatestack-docker --version

The launcher uses ambient AWS credentials supplied by the host
environment and does not mount credential files. Offline commands
do not require credentials. See the Docker README for installation,
temporary credentials and the explicit Docker socket opt-in required
for `deploy-image`.

## Can I modify the generated task definition file manually?

No. Edit the YAML and regenerate the JSON with `plan` or `apply`.
The JSON is generated configuration, and edits may be overwritten.

The explicit `register-task` command reads the existing JSON without
regenerating it. Run `plan` first if you have changed the YAML.
This distinction matters when diagnosing a task definition that
does not reflect your latest configuration.

## Will App::FargateStack delete resources it doesn't manage?

The framework aims to limit teardown to the configured stack, but
it also discovers and uses existing resources. Reusing an ALB,
IAM role, bucket or other resource can change shared infrastructure.
Review the plan and ownership before applying or destroying a stack.

External/shared ALBs and in-use or unverified certificates are
retained. A stack-owned certificate is retained by default, but
`certificate.retain: false` requests its deletion if it is unused.
SQS queues are retained by default and may be deleted using queue.retain:
false subject to the checks described under Queue Retention and Deletion.
S3 buckets are retained by default; bucket.retain: false requests
deletion subject to the ownership and emptiness checks described
under Bucket Retention and Deletion. Stack-managed EFS filesystems
are retained by default; efs.retain: false requests deletion of the
filesystem and all data. External EFS filesystems, ECR images and WAF
web ACLs are retained by teardown and may require separate cleanup.

Use `--dryrun destroy` to review a proposed teardown. Review the
reported retained resources and configuration afterwards; retention
does not mean that those resources stop incurring charges.
See the Notes on Deletion of Resources section for details.

## How can I contribute?

Feedback on real-world deployments, documentation improvements and
reproducible bug reports are welcome. Submit issues or pull requests
to the project repository.

When reporting a problem, include the App::FargateStack version,
a minimal configuration, the command and relevant diagnostics.
Remove credentials, secret values and other sensitive data.

The project favors lightweight deployment patterns and small,
incremental improvements over features that require a full
orchestration platform.

# BACKGROUND

This framework is the logical evolution of many projects that required
provisioning resources for ECS. Those early projects typically avoided
heavy IaaC tools like Terraform in favor of a lighter approach using
_bash_ scripts and the AWS CLI.

Naturally, as a Perl developer, I eventually concluded that Perl is a
superior "glue" language than _bash_. That led me to write `App::AWS`, a
lightweight Perl wrapper around the AWS CLI that eschewed the heavier
PAWS module. This wrapper proved to be a convenient and powerful way
to interact with the AWS CLI, combining Perl's magnificent data
structures with the CLI's JMESPath query capabilities.

What started as a simpler way to write provisioning scripts has now
evolved into the framework you see today: `App::FargateStack`.

In version 1.1.1, native AWS APIs have replaced the AWS CLI wrappers
for stack operations. The service adapters remain as a boundary between
the framework and the AWS API.

# HOW IT WORKS

While `App::FargateStack` is designed to be a high-level abstraction,
this section provides a brief overview of its internal mechanics for
users who wish to understand its behavior more deeply for debugging or
contribution purposes.

## Native AWS API Clients

`App::FargateStack` uses native `Amazon::API` service classes and
`Amazon::S3::Lite` rather than shelling out to the AWS CLI. The service
adapters use Perl data structures for requests and responses, and
`Amazon::Credentials` resolves the selected credentials.

Use `--log-level debug` for API diagnostics or `trace` for detailed
request and response logging. Trace logs may contain sensitive data.

## The YAML File as a State Record

The YAML holds desired settings together with discovered and provisioned
resource identifiers. Plan normally writes discovered values and defaults;
apply records resources as they are created. The saved identifiers can
reduce discovery calls on subsequent runs, but do not establish that
every resource still exists or matches its configuration.

Keep a protected copy of each stack configuration. If using version
control, review the contents before committing; never commit plaintext
secrets or credentials. Use `--no-cache` to refresh supported cached
resource details, and `--no-update` on plan to avoid rewriting the YAML.

## Intermediate Artifacts

The framework generates local JSON files such as
`taskdef-{task-name}.json` before registering task definitions.
These are generated from the YAML during plan and apply.
The explicit register-task command consumes the existing JSON.

The generated `web-acl.json` is a snapshot of the AWS web ACL, not a
desired-state input file. Manage WAF rules in the YAML. Neither
generated JSON file is intended for manual editing.

# ADDITIONAL RESOURCES

- Repository

    [https://github.com/rlauer6/App-FargateStack](https://github.com/rlauer6/App-FargateStack)

- Docker Hub

    [https://hub.docker.com/r/rlauer/app-fargatestack](https://hub.docker.com/r/rlauer/app-fargatestack)

- Website

    [https://app-fargatestack.tbcdevelopmentgroup.com](https://app-fargatestack.tbcdevelopmentgroup.com)

- CPAN

    [https://metacpan.org/pod/App::FargateStack::Pod](https://metacpan.org/pod/App::FargateStack::Pod)

- AWS Links
    - [AWS Fargate](https://aws.amazon.com/fargate/)
    - [AWS ECS](https://aws.amazon.com/ecs/)
    - [AWS ECR](https://aws.amazon.com/ecr/)

# CONTRIBUTING

To build App::FargateStack from source, or to contribute a change, see
[README-HACKING.md](https://github.com/rlauer6/App-FargateStack/blob/main/README-HACKING.md).
It describes how to use the development image, which has everything you
need except Docker and `git`.

# SEE ALSO

[Amazon::API](https://metacpan.org/pod/Amazon%3A%3AAPI), [Amazon::S3::Lite](https://metacpan.org/pod/Amazon%3A%3AS3%3A%3ALite), [Amazon::Credentials](https://metacpan.org/pod/Amazon%3A%3ACredentials), [CLI::Simple](https://metacpan.org/pod/CLI%3A%3ASimple)

# AUTHOR

Rob Lauer - rclauer@gmail.com

# LICENSE

This module is free software; you can redistribute it and/or modify it
under the same terms as Perl itself.  See
[https://dev.perl.org/licenses/](https://dev.perl.org/licenses/) for more information.

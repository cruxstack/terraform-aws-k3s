# terraform-aws-k3s

Terraform module to run a self-managed [K3s](https://k3s.io) Kubernetes
cluster on Amazon EC2, with servers and agents in Auto Scaling groups that
bootstrap themselves.

## Features

- Kubernetes on plain EC2, with no EKS control plane to pay for
- Nodes elect a leader and join the cluster on their own, without SSH
- Kubeconfig published to SSM Parameter Store, ready for `kubectl`
- Spot agents by default, across a mix of instance types
- Optional Elastic IPs and Route 53 records for the servers
- Optional IAM roles for service accounts through a cluster OIDC provider
- Node logs in CloudWatch and shell access through SSM Session Manager

## Usage

```hcl
module "k3s" {
  source = "github.com/cruxstack/terraform-aws-k3s?ref=v0.x.x"

  k3s_admin_allowed_cidrs = ["203.0.113.10/32"]

  k3s_server_instances = {
    assign_public_ip = true
    vpc_subnet_ids   = ["subnet-0123456789abcdef0"]
  }
}
```

Nodes run Amazon Linux 2023 for x86_64, so instance types must be x86_64.
Agents get no public IP, so their subnets need a NAT gateway or other route to
the internet.

Once the leader is up, fetch the kubeconfig:

```bash
aws ssm get-parameter \
  --name "/k3s-cluster/server/kubeconfig" \
  --with-decryption \
  --query "Parameter.Value" --output text \
  > kubeconfig.yaml

export KUBECONFIG=./kubeconfig.yaml
kubectl get nodes
```

## Inputs

This module also accepts the [`cloudposse/label/null`](https://registry.terraform.io/modules/cloudposse/label/null/latest) context inputs, such as `name`, `tags` and `context`.

| Name | Description | Type | Default | Required |
| --- | --- | --- | --- | --- |
| `k3s_server_instances` | Instance configuration for K3s server instances. | `object` | `{}` | no |
| `k3s_agent_instances` | Instance configuration for K3s agent instances. | `object` | `{}` | no |
| `k3s_version` | K3s version to install: `stable`, `latest`, or a release such as `v1.33.1+k3s1`. | `string` | `"stable"` | no |
| `k3s_admin_allowed_cidrs` | List of CIDR blocks allowed access for cluster control. | `list(string)` | `[]` | no |
| `vpc_security_group_managed_rules` | HTTP and HTTPS ingress rules for the nodes, each with `enabled` and `cidrs`. Both are open to `0.0.0.0/0` by default. | `object` | `{}` | no |
| `vpc_security_group_ids` | IDs of security groups to attach to the EC2 instances. | `list(string)` | `[]` | no |
| `dns` | Route 53 A records for the servers' Elastic IPs: `enabled`, `parent_zone_id`, `names` and `ttl`. | `object` | `{}` | no |
| `k3s_oidc` | Cluster OIDC commonly used for IRSA support. | `object` | `{}` | no |
| `ssm_param_namespace` | SSM Parameter Store path for the cluster's `init-status` and `kubeconfig` parameters. | `string` | `"/k3s-cluster"` | no |
| `ssm_sessions` | SSM Session Manager configuration with optional bucket for session logs. | `object` | `{}` | no |
| `logs_group_retention` | Retention in days for CloudWatch Logs. | `number` | `90` | no |

See the [registry](https://registry.terraform.io/modules/cruxstack/k3s/aws/latest?tab=inputs)
for every input.

## Outputs

| Name | Description |
| --- | --- |
| `eip_public_ips` | Public IPs of the servers' Elastic IPs (empty unless `eip_enabled`). |
| `kubeconfg_ssm_parameter` | Name of the SSM parameter that holds the kubeconfig. |
| `oidc_issuer_host` | OIDC issuer host. |
| `oidc_issuer_url` | OIDC issuer URL. |
| `oidc_provider_arn` | ARN of the IAM OIDC provider. |
| `oidc_test_iam_role_arn` | ARN of the IRSA test role (empty unless `test_assets_enabled`). |
| `oidc_test_kube_manifest` | Manifest for a pod that tests IRSA with the test role. |
| `security_group_id` | ID of the security group shared by all nodes. |
| `security_group_name` | Name of the security group shared by all nodes. |

## Instances

`k3s_server_instances` and `k3s_agent_instances` fields:

| Field | Servers | Agents |
| --- | --- | --- |
| `count` | `1` | `0` |
| `types` | `t3.small`, `t3a.small` | `t3.small`, `t3a.small` |
| `vpc_subnet_ids` | required | the servers' subnets |
| `key_name` | none | none |
| `assign_public_ip` | `false` | n/a, never |
| `eip_enabled` | `false` | n/a |
| `spot` | n/a, always on-demand | `{ enabled = true, allocation_strategy = "capacity-optimized" }` |

`types` is a list of `{ type, weight }`, used as the overrides of a mixed
instances policy. Agents are replaced after 7 days.

## How it works

1. Every node runs the same user data. The first server to create the
   `<ssm_param_namespace>/server/init-status` parameter becomes the leader and
   starts K3s with embedded etcd.
2. The leader publishes its kubeconfig as a `SecureString` parameter at
   `<ssm_param_namespace>/server/kubeconfig`. It points at the first name in
   `dns.names` when set, else the leader's public IP, else its private IP.
3. Other servers and the agents wait for the leader, then join it. A node that
   waits more than 10 minutes terminates itself, and its Auto Scaling group
   replaces it.

Every node runs the CloudWatch agent, which sends its system logs (not pod
logs) to a log group named after the cluster.

The node role has `AmazonSSMManagedInstanceCore`, write access to its log
group, `ssm:GetParameter` and `ssm:PutParameter` under the namespace,
`ec2:DescribeInstances`, and `ec2:TerminateInstances` on the node itself.

Things to know:

- Nodes create the SSM parameters, not Terraform, so `terraform destroy`
  leaves them. Delete them before you create a cluster in the same namespace
  again, or the new servers try to join the old leader.
- Give each cluster in an account and region its own `ssm_param_namespace`.
- The user data holds the cluster join token and, with OIDC, the service
  account signing key. Anyone who can read the instances' user data can read
  them.

## Networking

All nodes share one security group. It allows all traffic between nodes,
HTTP and HTTPS from `vpc_security_group_managed_rules`, and the API server
from `k3s_admin_allowed_cidrs`. The rule for `k3s_admin_allowed_cidrs` uses
protocol `-1`, so it allows all traffic from those CIDRs, not only port 6443.

With `eip_enabled`, the module creates one Elastic IP per server, and the
[eip-manager](https://github.com/cruxstack/terraform-aws-eip-manager) module
attaches them to the server instances. With `dns.enabled` as well, it creates
an A record for each name in `dns.names`, in the `dns.parent_zone_id` zone,
pointing at the Elastic IPs.

## IAM roles for service accounts

With `k3s_oidc = { enabled = true }`, the module creates:

- A public S3 bucket that serves the cluster's OIDC discovery document and
  keys, which the leader publishes.
- An IAM OIDC provider for that bucket, with the `sts.amazonaws.com`
  audience.
- A key pair the API server signs service account tokens with.

The module doesn't install the pod identity webhook. Set `AWS_ROLE_ARN` and
`AWS_WEB_IDENTITY_TOKEN_FILE` on pods yourself. With `test_assets_enabled`,
the module also creates a test role, and `oidc_test_kube_manifest` is a pod
that assumes it and calls `sts get-caller-identity`.

## License

Apache-2.0. See [LICENSE](LICENSE).

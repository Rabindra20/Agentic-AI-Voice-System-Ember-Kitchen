locals {
  envs_rag = {
    demo = {
      ec2 = {
        instance_type = "t3.small"
        # key_pair_name  = "Rabindra-keypair-demo"  # set after creating key pair in EC2 console
        key_pair_name    = "" # SSM Session Manager enabled via IAM profile — no key pair needed
        allowed_ssh_cidr = "10.0.0.0/8"
        volume_size      = 20
        volume_type      = "gp3"
      }
      qdrant_port_rest = 6333
      qdrant_port_grpc = 6334
    }
  }
  rag_config = local.envs_rag[var.env]
}

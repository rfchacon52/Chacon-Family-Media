NODE_SG=$(aws eks describe-cluster \
  --name chacon-cluster \
  --query "cluster.resourcesVpcConfig.clusterSecurityGroupId" \
  --output text)

echo "EKS Primary SG: $NODE_SG"




VPC_ID=$(aws eks describe-cluster --name chacon-cluster --query "cluster.resourcesVpcConfig.vpcId" --output text) 
echo "VPC_ID is: $VPC_ID"

EFS_SG=$(aws ec2 create-security-group \
  --group-name "efs-mount-sg" \
  --description "Security group for EFS mount targets" \
  --vpc-id "$VPC_ID" \
  --query "GroupId" \
  --output text)


echo "Security-group for EFS: $EFS_SG"

# AWS Backup and Restore Guide

This project uses AWS Backup for daily backups of the Terraform-managed Piwigo EFS file system, MySQL EBS volume, and private S3 photo bucket.

## What is backed up

| Resource | Backup coverage |
| --- | --- |
| `aws_efs_file_system.piwigo` | The EFS file system containing Piwigo's `/config` and `/gallery` data |
| MySQL PVC `data-piwigo-mysql-0` | Its dynamically provisioned EBS volume, selected by the `BackupPlan=chacon-family-daily` tag |
| `aws_s3_bucket.photos` | Objects and supported object versions in the gallery bucket |

The MySQL EBS backup is a crash-consistent volume snapshot, not an application-consistent or point-in-time database backup. For stronger database recovery guarantees, also take logical MySQL backups.

## Schedule and retention

- The plan `${var.cluster_name}-daily-backups` runs every day at **05:00 UTC**.
- Recovery points are kept for **35 days** and then expire automatically.
- EFS and S3 are selected explicitly in `backup.tf`. The MySQL EBS volume is selected by a dedicated tag that Terraform applies to the volume discovered from the bound PVC.
- The S3 bucket's versioning is enabled in `s3.tf`.
- The gallery bucket uses `force_destroy = false`; empty all object versions before destroying the bucket to avoid accidental photo loss.
- Backups are stored in the `${var.cluster_name}-backup-vault` vault. No customer-managed KMS key is configured; AWS Backup uses its default vault encryption.
- The vault is configured with `force_destroy = false`, so Terraform will not silently delete recovery points. A Terraform destroy can be blocked while recovery points remain.

AWS Backup storage, API requests, and restore activity may incur charges. Costs depend on protected data size, change rate, retention, and restores. Review AWS Backup and S3 pricing for the deployment region.

## Enable and verify backups

1. Deploy the Terraform changes using the repository's normal GitHub Actions plan/apply workflow.
2. In the AWS Backup console for the configured AWS region (`aws_region`, default `us-east-1`), verify that **EFS**, **S3**, and **EC2** are enabled under **Settings → Service opt-in**. This configuration is account- and region-wide and is intentionally not changed by this Terraform module.
3. Open **Backup plans** and select `${var.cluster_name}-daily-backups` to verify its rule and resource assignment.
4. Open **Backup vaults** and select `${var.cluster_name}-backup-vault`. After the first scheduled run, confirm that successful EFS, S3, and EBS recovery points appear.

## Restore EFS

AWS Backup restores EFS data into a recovery directory; it does not overwrite the original files in place. Plan to inspect and copy the recovered data to the paths used by Piwigo.

1. In the AWS Backup console, select **Protected resources**, choose the EFS file system, select a recovery point, and choose **Restore**.
2. Prefer **Restore to a new file system** for recovery/testing. Choose the appropriate region, encryption, and file-system options, and start the restore job.
3. When the restore job completes, create mount targets in the VPC/subnets where a recovery client can reach them. Allow NFS (TCP 2049) from that client in the EFS security group.
4. Mount the restored file system from a maintenance host in the VPC. AWS Backup places restored files under a directory named like `aws-backup-restore_<timestamp>` at the file-system root. Review the directory and identify the Piwigo config/gallery content before copying.
5. Before replacing live Piwigo files, stop writes by scaling down the Piwigo deployment:

   ```bash
   kubectl scale deployment piwigo-app -n piwigo --replicas=0
   ```

6. Copy the needed recovered content into the active EFS file system's corresponding directories, preserving ownership and permissions. If restoring to the original file system, the same recovery-directory behavior applies. Do not remove the recovery directory until the application data has been verified.
7. Scale Piwigo back up and verify the site and gallery:

   ```bash
   kubectl scale deployment piwigo-app -n piwigo --replicas=2
   kubectl get pods -n piwigo
   ```

## Restore MySQL EBS volume

AWS Backup restores an EBS recovery point to a **new** volume; it cannot overwrite the volume attached to the running database.

1. In the AWS Backup console, select **Protected resources**, choose the MySQL EBS volume, select a recovery point, and choose **Restore**.
2. Restore to a new volume in the same Availability Zone as the EKS worker that will use it. Wait for the restore job to complete and record the new volume ID.
3. Stop MySQL and preserve the original PVC/volume until recovery is verified:

   ```bash
   kubectl scale deployment mysql -n piwigo --replicas=0
   ```

4. Perform a planned Kubernetes storage cutover: bind a replacement PersistentVolume/PersistentVolumeClaim to the restored volume using the EBS CSI driver (`ebs.csi.aws.com`), and update the MySQL deployment's claim reference. This project currently creates the MySQL PVC dynamically, so the Terraform configuration must be updated for that cutover to avoid Terraform restoring the old claim.
5. Start MySQL and verify database recovery before deleting or releasing the original volume:

   ```bash
   kubectl scale deployment mysql -n piwigo --replicas=1
   kubectl get pods -n piwigo
   ```

For transaction-consistent or point-in-time recovery, restore from a logical database backup instead of relying only on an EBS snapshot.

## Restore S3 objects

1. In the AWS Backup console, select **Protected resources**, choose the S3 bucket, select the desired recovery point, and choose **Restore**.
2. Choose a full-bucket or item-level restore. AWS Backup restores only the latest object version by default; select additional/all versions if needed.
3. Choose the source bucket or, preferably for a cautious recovery, a separate destination bucket. Any destination bucket must have versioning enabled.
4. Select the restore role and start the job. Monitor the job under **Restore jobs**.
5. Verify the restored objects and permissions before directing applications or users to the destination bucket.

S3 restores are non-destructive: AWS Backup does not remove current objects, and objects already present at the destination may be skipped. Restoring to a separate versioned bucket is safer when you need to compare or recover without changing the live gallery.

## Removing backups

Recovery points expire after 35 days. To destroy the AWS Backup vault sooner, first intentionally delete its recovery points from the AWS Backup console and then remove the vault. Deleting recovery points is permanent; confirm you no longer need them before doing so.

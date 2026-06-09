# How to restore backup's snapshot ?

## **1** - Identify the volumesnapshot you want to restore

Find the snapshot that was created by the ScheduledBackup. Run:

```bash
kubectl get volumesnapshots -A
```

Find the one matching the cluster you want to restore. For example, if your original cluster was platform-data-idm-db-postgres, you may find a snapshot like:

```bash
NAMESPACE         NAME
platform-data     snapshot-platform-data-idm-db-postgres-...
```

Copy that full snapshot name.

## **2** - Update the restore manifest

Replace `specify-name-of-volume-snapshot` with the name of the VolumeSnapshot you found. For example:

```yaml
bootstrap:
  recovery:
    volumeSnapshots:
      storage:
        name: snapshot-platform-data-idm-db-postgres-20250507-0000
        kind: VolumeSnapshot
        apiGroup: snapshot.storage.k8s.io
```

You don’t need to modify the kind or apiGroup.

## **3** - Apply the restore manifest

```bash
kubectl apply -f restore-cluster.yaml
```

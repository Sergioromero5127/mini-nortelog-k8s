CLUSTER ?= mini-nortelog

.PHONY: cluster destroy

cluster:
	k3d cluster create --config k3d/cluster.yaml

destroy:
	k3d cluster delete $(CLUSTER)

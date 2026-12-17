CLUSTER ?= mini-nortelog

.PHONY: cluster destroy deploy

cluster:
	k3d cluster create --config k3d/cluster.yaml

destroy:
	k3d cluster delete $(CLUSTER)

deploy:
	kubectl apply -k k8s
	kubectl -n mini-nortelog wait --for=condition=available deployment --all --timeout=180s

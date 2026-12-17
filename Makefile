CLUSTER ?= mini-nortelog

.PHONY: cluster destroy deploy secret

cluster:
	k3d cluster create --config k3d/cluster.yaml

destroy:
	k3d cluster delete $(CLUSTER)

deploy:
	kubectl apply -k k8s
	kubectl -n mini-nortelog wait --for=condition=available deployment --all --timeout=180s

secret:
	kubectl create namespace mini-nortelog --dry-run=client -o yaml | kubectl apply -f -
	kubectl -n mini-nortelog create secret generic postgres-credentials --from-env-file=.env --dry-run=client -o yaml | kubectl apply -f -
	kubectl -n mini-nortelog label secret postgres-credentials app=postgres part-of=mini-nortelog --overwrite

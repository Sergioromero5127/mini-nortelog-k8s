CLUSTER ?= mini-nortelog
IMAGES  := nginx:1.27.5-alpine traefik/whoami:v1.10.3 postgres:16.9-alpine adminer:4.8.1

.PHONY: cluster secret deploy test images stop start destroy

cluster:
	k3d cluster create --config k3d/cluster.yaml

secret:
	kubectl create namespace mini-nortelog --dry-run=client -o yaml | kubectl apply -f -
	kubectl -n mini-nortelog create secret generic postgres-credentials --from-env-file=.env --dry-run=client -o yaml | kubectl apply -f -
	kubectl -n mini-nortelog label secret postgres-credentials app=postgres part-of=mini-nortelog --overwrite

deploy:
	kubectl apply -k k8s
	kubectl -n mini-nortelog wait --for=condition=available deployment --all --timeout=180s

test:
	@for h in web envios adminer; do \
	  ok=0; \
	  for i in $$(seq 1 60); do \
	    code=$$(curl -s -o /dev/null -w "%{http_code}" -H "Host: $$h.nortelog.localhost" http://localhost:8080); \
	    if [ "$$code" = "200" ]; then ok=1; break; fi; \
	    sleep 2; \
	  done; \
	  if [ $$ok -eq 1 ]; then echo "OK   $$h.nortelog.localhost (HTTP $$code)"; else echo "FAIL $$h.nortelog.localhost (HTTP $$code)"; exit 1; fi; \
	done

images:
	@for i in $(IMAGES); do docker pull --platform linux/amd64 $$i; done
	docker save --platform linux/amd64 -o /tmp/$(CLUSTER)-images.tar $(IMAGES)
	k3d image import /tmp/$(CLUSTER)-images.tar -c $(CLUSTER)
	rm -f /tmp/$(CLUSTER)-images.tar

stop:
	k3d cluster stop $(CLUSTER)

start:
	k3d cluster start $(CLUSTER)

destroy:
	k3d cluster delete $(CLUSTER)

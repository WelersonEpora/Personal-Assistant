<script setup>
// Casca minima: cada modo (captura/admin) monta o proprio layout dentro da
// router-view (ver docs/adr/0003-frontend-unico-pwa.md) - App.vue nao
// impoe nenhuma chrome visual compartilhada entre os dois modos.
// Unica excecao: a tarja do ambiente de homologacao (docs/adr/0032).
const ehHml = import.meta.env.VITE_APP_ENV === 'hml'
</script>

<template>
  <router-view />
  <div v-if="ehHml" class="tarja-hml"><span>Homologação</span></div>
</template>

<style scoped>
/* Sobreposta e sem capturar toque: nao muda a altura de nenhuma tela. */
.tarja-hml {
  position: fixed;
  top: 0; left: 0; right: 0;
  z-index: 1000;
  pointer-events: none;
  padding-top: env(safe-area-inset-top);
  border-top: 4px solid #b45309;
  text-align: center;
  line-height: 1;
}
.tarja-hml span {
  display: inline-block;
  padding: 2px 10px 4px;
  border-radius: 0 0 8px 8px;
  background: #b45309;
  color: #fff;
  font-size: 11px;
  font-weight: 700;
}
@media print {
  .tarja-hml { display: none; }
}
</style>

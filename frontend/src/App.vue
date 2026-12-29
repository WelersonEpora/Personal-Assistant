<script setup>
// Casca minima: cada modo (captura/admin) monta o proprio layout dentro da
// router-view (ver docs/adr/0003-frontend-unico-pwa.md) - App.vue nao
// impoe nenhuma chrome visual compartilhada entre os dois modos.
// Unica excecao: a tarja do ambiente de homologacao (docs/adr/0032).
const ehHml = import.meta.env.VITE_APP_ENV === 'hml'
if (ehHml) document.documentElement.classList.add('ambiente-hml')
</script>

<template>
  <router-view />
  <div v-if="ehHml" class="tarja-hml"><span>Homologação<span class="tarja-hml-detalhe">: ambiente de testes. Nada aqui afeta a produção.</span></span></div>
</template>

<style scoped>
/* Celular: sobreposta e sem capturar toque, nao muda a altura de nenhuma tela.
   Desktop: faixa listrada que empurra o app para baixo (--altura-faixa-hml, em
   tokens.css, descontada das telas de altura cheia). */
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
.tarja-hml > span {
  display: inline-block;
  padding: 2px 10px 4px;
  border-radius: 0 0 8px 8px;
  background: #b45309;
  color: #fff;
  font-size: 11px;
  font-weight: 700;
}
.tarja-hml-detalhe { display: none; }
@media (min-width: 761px) {
  .tarja-hml {
    height: var(--altura-faixa-hml);
    padding: 0;
    border: none;
    display: flex;
    align-items: center;
    justify-content: center;
    background: repeating-linear-gradient(135deg, #ffc107 0 18px, #ffcd39 18px 36px);
  }
  .tarja-hml > span {
    padding: 0;
    background: none;
    color: #212529;
    font-size: 14px;
  }
  .tarja-hml-detalhe { display: inline; }
}
@media print {
  .tarja-hml { display: none; }
}
</style>

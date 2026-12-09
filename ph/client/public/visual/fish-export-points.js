/* PH CHEATS — exportação liberada no visualizador web; a API de licenças permanece inalterada. */
(() => {
  window.fishCheckExport = async count => {
    const heading = document.getElementById('fish-mod-turns');
    if (heading) heading.textContent = 'Criação liberada';
    return {
      id: `ph-${crypto.randomUUID ? crypto.randomUUID() : Date.now()}`,
      user: 'visual-web',
      count: Number(count) || 1,
    };
  };

  window.fishChargeExport = async ticket => {
    if (!ticket || ticket.user !== 'visual-web') throw new Error('Exportação não autorizada.');
    return true;
  };
})();

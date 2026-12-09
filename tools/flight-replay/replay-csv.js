// RFC-style CSV quoting, including escaped quotes and newlines in event detail.
export function parseCsv(text) {
  const records = []; let record = [], field = '', quoted = false;
  const input = String(text).replace(/^\uFEFF/,'');
  for (let i=0;i<=input.length;i++) {
    const c=input[i];
    if (c==='"') {
      if (quoted && input[i+1]==='"') {field+='"';i++;}
      else if (quoted || !field) quoted=!quoted;
      else field+=c;
    } else if ((c===',' || c==='\n' || c===undefined) && !quoted) {
      record.push(field.replace(/\r$/,''));field='';
      if(c!==',') {if(record.some(Boolean))records.push(record);record=[];}
    } else if (c!==undefined) field+=c;
  }
  if (quoted) throw new Error('The CSV ends inside a quoted field. Choose a complete export.');
  if(records.length<2)return [];
  const header=records.shift().map(key=>key.trim());
  return records.filter(row=>row.length>=header.length).map(row=>Object.fromEntries(header.map((key,i)=>[key,row[i]])));
}

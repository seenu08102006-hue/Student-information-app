const bytes=(s:string)=>new TextEncoder().encode(s);
export const b64url=(b:Uint8Array)=>btoa(String.fromCharCode(...b)).replaceAll("+","-").replaceAll("/","_").replace(/=+$/,"");
export function unbase64(s:string):Uint8Array<ArrayBuffer>{
 return Uint8Array.from(atob(s.replaceAll("-","+").replaceAll("_","/").padEnd(Math.ceil(s.length/4)*4,"=")),c=>c.charCodeAt(0));
}
export const baseJSON=(x:unknown)=>b64url(bytes(JSON.stringify(x)));
export async function hash(token:string){return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",bytes(token))),b=>b.toString(16).padStart(2,"0")).join("")}
async function aes(secret:string){
 if(!/^[a-fA-F0-9]{64}$/.test(secret))throw Error("Billing encryption key missing");
 return await crypto.subtle.importKey("raw",Uint8Array.from(secret.match(/../g)!,x=>parseInt(x,16)),"AES-GCM",false,["encrypt","decrypt"]);
}
export async function seal(token:string,secret:string,hash:string){
 const iv=crypto.getRandomValues(new Uint8Array(12));
 const cipher=await crypto.subtle.encrypt({name:"AES-GCM",iv,additionalData:bytes(hash)},await aes(secret),bytes(token));
 return b64url(iv)+"."+b64url(new Uint8Array(cipher));
}
export async function unseal(cipher:string,secret:string,hash:string){
 const [iv,body]=cipher.split(".");
 return new TextDecoder().decode(await crypto.subtle.decrypt({name:"AES-GCM",iv:unbase64(iv),additionalData:bytes(hash)},await aes(secret),unbase64(body)));
}
export async function signAssertion(privateKey:string,claims:unknown){
 const key=await crypto.subtle.importKey("pkcs8",unbase64(privateKey.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g,"")),{name:"RSASSA-PKCS1-v1_5",hash:"SHA-256"},false,["sign"]);
 const body=baseJSON({alg:"RS256",typ:"JWT"})+"."+baseJSON(claims);
 return body+"."+b64url(new Uint8Array(await crypto.subtle.sign("RSASSA-PKCS1-v1_5",key,bytes(body))));
}

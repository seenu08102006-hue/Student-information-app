import {unbase64} from "./crypto.ts";
import {BillingError,dict} from "./subscription_state.ts";
// Verify Google's signed OIDC token using the fixed Google JWKS endpoint.
// Never honor URLs or keys embedded in a received JWT.
export async function verifyPush(header:string|null,audience:string,email:string,subject:string){
 if(!audience||!email||!subject)throw new BillingError(503,"Notifications not configured.");
 if(!header?.startsWith("Bearer ")||header.length>12000)throw new BillingError(401,"Unauthorized notification.");
 try{
  const jwt=header.slice(7).split(".");
  if(jwt.length!==3)throw Error();
  const decoder=new TextDecoder(),h=dict(JSON.parse(decoder.decode(unbase64(jwt[0])))),p=dict(JSON.parse(decoder.decode(unbase64(jwt[1]))));
  const now=Math.floor(Date.now()/1000);
  if(h.alg!=="RS256"||typeof h.kid!=="string"||
     !["https://accounts.google.com","accounts.google.com"].includes(String(p.iss))||
     p.aud!==audience||p.email!==email||p.sub!==subject||p.email_verified!==true||
     typeof p.exp!=="number"||p.exp<=now||typeof p.iat!=="number"||p.iat>now+30||p.iat<now-3700)throw Error();
  const res=await fetch("https://www.googleapis.com/oauth2/v3/certs",{signal:AbortSignal.timeout(8000)});
  if(!res.ok)throw new BillingError(503,"Notification identity verification unavailable.");
  const keys=dict(await res.json()).keys;
  if(!Array.isArray(keys))throw Error();
  const jwk=keys.find(k=>k.kid===h.kid&&k.kty==="RSA");
  if(!jwk)throw Error();
  const key=await crypto.subtle.importKey("jwk",jwk,{name:"RSASSA-PKCS1-v1_5",hash:"SHA-256"},false,["verify"]);
  if(!await crypto.subtle.verify("RSASSA-PKCS1-v1_5",key,unbase64(jwt[2]),new TextEncoder().encode(jwt[0]+"."+jwt[1])))throw Error();
 }catch(e){if(e instanceof BillingError)throw e;throw new BillingError(401,"Unauthorized notification.")}
}
